# Étape 3 - Optimiser et sécuriser le schéma PostgreSQL

Toute la configuration est **dans DBT** (`dbt/models/marts/_marts__models.yml`) :
DBT crée tables, contraintes et index à chaque matérialisation, donc ils ne peuvent
pas être oubliés lors d'une reconstruction.

## Contraintes d'intégrité (contrats DBT `enforced`)

Avec `contract: {enforced: true}`, DBT vérifie à la compilation que le modèle produit
exactement les colonnes et types déclarés, puis crée la table avec ces contraintes
appliquées par PostgreSQL (une ligne invalide fait échouer le build).

| Table | Contraintes |
|---|---|
| `dim_weather_stations` | PK `station_id` ; NOT NULL ; CHECK `network`, latitude ∈ [-90, 90], longitude ∈ [-180, 180] |
| `dim_date` | PK `date_key` ; UNIQUE `full_date` |
| `fct_weather_observations` | PK `observation_id` ; **UNIQUE (`station_id`, `observed_at_utc`)** (grain) ; **FK** `station_id` → `dim_weather_stations`, **FK** `date_key` → `dim_date` ; NOT NULL sur clés et horodatages ; 9 CHECK physiques (humidité 0-100 %, vent ≥ 0, direction 0-360°, pluie ≥ 0, nébulosité 0-9 octas) |

Vérifié dans le catalogue : 7 contraintes PK/FK/UNIQUE et 12 contraintes CHECK.
Les FK déclarées avec `to: ref(...)` créent aussi la dépendance dans le DAG : les
dimensions sont toujours construites avant la table de faits.

Les colonnes numériques ont une précision explicite (`numeric(5,1)`...) : DBT signalait
un risque d'arrondi non maîtrisé avec un `numeric` sans précision.

## Index

| Index | Type | Colonnes | Requêtes visées |
|---|---|---|---|
| PK | B-tree unique | `observation_id` | unicité |
| Contrainte UNIQUE | B-tree unique | `station_id, observed_at_utc` | filtre par station (colonne de tête) et par station + période ; jointure station |
| `date_key` | **BRIN** | `date_key` | jointure `dim_date`, agrégations journalières/mensuelles |
| `observed_at_utc` | **BRIN** | `observed_at_utc` | filtres de période toutes stations |

Choix volontairement limités (« éviter les index inutiles ») :
* pas d'index séparé sur `station_id` : couvert par la contrainte UNIQUE composite ;
* pas d'index sur les dimensions hors PK : 6 et 1 461 lignes ;
* **BRIN** plutôt que B-tree pour les colonnes temporelles : les relevés sont insérés
  dans l'ordre chronologique, un BRIN (résumé min/max par bloc) est quasiment aussi
  efficace et **~300 fois plus petit**.

## Vérification des performances (`scripts/benchmark_indexes.sql`)

Avec 4 950 lignes, PostgreSQL lit toute la table (plus rapide qu'un index) : les gains
ne sont pas mesurables. Le benchmark simule donc la volumétrie cible : **20 stations
× 1 an au pas de 10 min = 1 051 200 lignes (161 Mo)**, même structure, mêmes index.

| Requête (usage Data Science) | Sans index | Avec index | Plan |
|---|---|---|---|
| Q1 - 1 station, 1 semaine | 36,2 ms | **2,8 ms** (×13) | Bitmap Index Scan sur (station_id, observed_at_utc) |
| Q2 - moyenne journalière, toutes stations, 1 mois (8 % de la table) | 41,9 ms | 27,8 ms | Bitmap Index Scan BRIN `date_key` |
| Q3 - toutes stations, 1 journée | 36,1 ms | **5,0 ms** (×7) | Bitmap Index Scan BRIN `observed_at_utc` |

Comparaison B-tree / BRIN sur `date_key` (même volumétrie) :

| | B-tree | BRIN |
|---|---|---|
| Taille | 7,2 Mo | **24 ko** |
| 1 mois | 31,6 ms | 27,8 ms |
| 1 jour | 0,9 ms | 1,8 ms |

→ BRIN retenu : performances équivalentes, coût de stockage et de maintenance négligeable.

## Sécurisation

* **Moindre privilège** (cf. étape 0) : `airbyte_user` n'écrit que dans `raw`,
  `dbt_user` lit `raw` et possède les couches DBT, `ds_reader` est en **lecture seule**
  sur `marts` uniquement (`default_transaction_read_only = on`).
* Droits de lecture re-appliqués par DBT à chaque build (`+grants: select: [ds_reader]`
  dans `dbt_project.yml`) : une table reconstruite ne perd pas ses droits.
* `REVOKE` des droits par défaut de `PUBLIC` sur la base et le schéma `public`.
* Aucun secret dans le dépôt : `.env` (ignoré par git), `profiles.yml` lit les variables
  d'environnement. En production : AWS Secrets Manager + SSL `verify-full` sur RDS.

## Cohérence après transformation

* Build relancé **deux fois de suite** pour vérifier l'idempotence (cf. journal : un nom
  de contrainte fixe provoquait une collision au 2e build ; corrigé).
* Volumétrie contrôlée de bout en bout : 1 143 + 1 899 + 1 908 = **4 950** relevés RAW
  → 4 950 lignes dans `fct_weather_observations`, 0 doublon sur le grain.
