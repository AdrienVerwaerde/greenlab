# Étape 2 - Transformer les données météorologiques avec DBT

## Projet DBT
* `dbt/dbt_project.yml` : projet `greenlab_forecast`, profil `greenlab`.
* `dbt/profiles.yml` : connexion PostgreSQL **entièrement par variables d'environnement**
  (aucun secret dans le dépôt). Validée par `dbt debug`.
* Package `dbt_utils` (surrogate keys, date spine, tests génériques).
* Macro `generate_schema_name` : schémas lisibles `staging` / `intermediate` / `marts`
  au lieu de `staging_marts`.

## Sources DBT
| Source | Fichier | Tables |
|---|---|---|
| `infoclimat` | `models/staging/infoclimat/_infoclimat__sources.yml` | `raw.infoclimat` |
| `weather_underground` | `models/staging/weather_underground/_weather_underground__sources.yml` | `raw.wu_ichtegem_<DDMMYY>`, `raw.wu_la_madeleine_<DDMMYY>` (14 tables) |

Fraîcheur déclarée sur `_airbyte_extracted_at` (warn > 26 h, error > 50 h).
Tous les modèles lisent les données via `{{ source() }}`, jamais par nom de table en dur :
le lineage part bien des tables Airbyte.

## Architecture en couches

```mermaid
flowchart LR
    subgraph raw
        r1[infoclimat]
        r2[wu_ichtegem_DDMMYY x7]
        r3[wu_la_madeleine_DDMMYY x7]
    end
    subgraph seeds
        s1[weather_underground_stations]
        s2[wind_direction_cardinals]
    end
    subgraph staging["staging (tables)"]
        a[stg_infoclimat__stations]
        b[stg_infoclimat__observations]
        c[stg_weather_underground__observations]
        d[stg_weather_underground__stations]
        e[stg_weather_underground__wind_directions]
    end
    subgraph intermediate["intermediate (vues)"]
        f[int_weather_observations__unioned]
        g[int_weather_stations__unioned]
    end
    subgraph marts["marts (tables)"]
        h[fct_weather_observations]
        i[dim_weather_stations]
        j[dim_date]
    end
    r1 --> a & b
    r2 & r3 --> c
    s1 --> d
    s2 --> e
    b & c & d & e --> f
    a & d & f --> g
    f --> h
    g --> i
    i & j -.FK.-> h
```

| Couche | Matérialisation | Responsabilité |
|---|---|---|
| **staging** | **tables** (cf. ci-dessous) | 1 modèle par source : renommage en anglais/snake_case, typage, **unités métriques**, `""` → NULL, déduplication sur la dernière extraction Airbyte. Aucune jointure entre sources. |
| **intermediate** | vues | **Unification** des sources : horodatage UTC commun, heure locale, direction du vent en degrés **et** cardinal pour toutes les sources, référentiel stations unifié + statistiques (pas de mesure, couverture). |
| **marts** | tables | **Schéma en étoile** pour les Data Scientists. |

**Pourquoi staging en tables et pas en vues ?** En mode Overwrite, Airbyte remplace
chaque table RAW par `DROP TABLE` + `RENAME`. Une vue DBT qui lit une table RAW bloque
ce `DROP` : la 2e synchronisation a échoué (*cannot drop table infoclimat because other
objects depend on it*). Matérialisée en tables, la couche staging est une copie : plus
aucun objet DBT ne dépend directement de `raw`, ingestion et transformation sont
découplées. Coût : quelques Mo de stockage.

## Standardisation et harmonisation

| Sujet | InfoClimat | Weather Underground | Résultat |
|---|---|---|---|
| Horodatage | `dh_utc` (UTC) | date de l'onglet + `Time`, **heure locale** | `observed_at_utc` (timestamptz) + `observed_at_local` |
| Température / point de rosée | °C (texte) | °F (`"53.4 °F"`) | °C, 1 décimale |
| Vent | km/h, degrés | mph, libellé (`NNW`, `North`…) | km/h, degrés + rose des 16 vents |
| Pression | hPa | inHg (`"30.01 in"`) | hPa |
| Pluie | mm sur 1 h / 3 h | in/h (intensité), in (cumul) | mm/h, mm |
| Valeurs manquantes | `""` ou null | cellule vide | NULL |

Macros de conversion : `dbt/macros/units.sql` (`parse_numeric`, `fahrenheit_to_celsius`,
`mph_to_kmh`, `inhg_to_hpa`, `inch_to_mm`).

**Fuseau horaire des stations WU** : vérifié empiriquement en comparant La Madeleine à
Lille-Lesquin (station synop à ~10 km, en UTC) :

| Décalage appliqué | Corrélation | Écart absolu moyen |
|---|---|---|
| UTC + 0 h | 0,816 | 1,68 °C |
| UTC + 1 h | 0,935 | 1,06 °C |
| **UTC + 2 h** | **0,991** | **0,52 °C** |
| UTC + 3 h | 0,969 | 0,74 °C |

→ heure locale CEST (UTC+2 en octobre). Le fuseau IANA (`Europe/Paris`,
`Europe/Brussels`) est stocké par station : la conversion gère aussi l'heure d'hiver.

## Schéma en étoile (marts)

| Table | Grain | Lignes | Contenu |
|---|---|---|---|
| `fct_weather_observations` | 1 relevé = station × horodatage UTC | 4 950 | toutes les mesures des deux réseaux (colonnes propres à une source à NULL pour l'autre : **aucune information perdue**) |
| `dim_weather_stations` | 1 station | 6 | métadonnées InfoClimat (licence, type synop/static…) + **métadonnées des stations amateurs** (seed `weather_underground_stations` : matériel, logiciel, altitude, ville…) |
| `dim_date` | 1 jour | 1 461 (2024-2027) | calendrier : week-end, saison, semaine ISO… (variables utiles à la prévision de demande) |

Choix :
* **Clé de station naturelle** (`station_id`) : identifiants stables et uniques entre
  les réseaux, pas d'historisation nécessaire (SCD) à ce stade.
* `observation_id` = hash MD5 (`station_id`, `observed_at_utc`) : clé technique déterministe.
* `date_key` = **date locale** de la station : la consommation électrique suit l'heure légale.

## Exécution

```bash
make deps && make build    # ou : docker compose --profile tools run --rm dbt build
```
Résultat : 2 seeds, 5 tables staging, 2 vues intermediate, 3 tables marts, en ~2 s.
