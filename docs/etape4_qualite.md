# Étape 4 - Tests de qualité et documentation des données

## Stratégie
1. **Tests standards DBT d'abord**, sur les clés, les relations et les valeurs critiques.
2. Puis un **nombre limité de règles métier** simples et explicables.
3. Les tests ne vérifient pas seulement la présence des données : ils contrôlent aussi la
   **validité** (plages physiques), la **cohérence** (entre colonnes et entre stations),
   la **continuité** (trous dans les séries) et la **fraîcheur**.
4. Les lignes en échec sont stockées (`store_failures`) dans `dbt_test__audit` pour analyse.

Exécution : `make build` (modèles et tests dans l'ordre du DAG : un test en échec
bloque les modèles en aval) ou `make test`.

## Inventaire (90 tests + fraîcheur des 15 sources)

| Catégorie | Exemples | Niveau |
|---|---|---|
| **Unicité / clés** | `unique` + `not_null` sur toutes les PK ; `unique_combination_of_columns(station_id, observed_at_utc)` en staging, intermediate et marts | sources → marts |
| **Relations** | `relationships` fct → `dim_weather_stations`, fct → `dim_date` ; relevés staging → stations | staging, marts |
| **Valeurs acceptées** | réseau, type de station, pays, fuseau, **rose des 16 vents**, pas de mesure nominal | seeds, staging, marts |
| **Plages physiques** (`dbt_utils.accepted_range`) | température -30/45 °C, humidité 0-100 %, pression 940-1060 hPa, vent, pluie, UV 0-15, rayonnement 0-1400 W/m², nébulosité 0-9 | marts |
| **Référentiel** | tout libellé de vent WU doit exister dans `wind_direction_cardinals` | staging |
| **Fraîcheur** | `dbt source freshness` sur `_airbyte_extracted_at` (warn 26 h / error 50 h) | sources |

### Tests métier personnalisés

| Test | Type | Règle | Ce qu'il détecte |
|---|---|---|---|
| `dew_point_not_above_temperature` | dbt_utils.expression_is_true | point de rosée ≤ température + 0,5 °C | capteur défaillant, colonnes inversées |
| `gust_not_below_mean_wind` | dbt_utils.expression_is_true | rafale ≥ vent moyen | erreur de conversion / d'inversion |
| `local_time_consistent_with_utc` | dbt_utils.expression_is_true | heure locale − UTC ∈ [0 h, 2 h] | mauvaise conversion de fuseau |
| `no_observation_gap` | **test générique maison** (`macros/tests/`) | pas de trou > 30 min (WU) / 120 min (InfoClimat) | capteur en panne, synchro incomplète (warn) |
| `assert_neighbor_stations_temperature_consistency` | singulier | écart horaire La Madeleine / Lille-Lesquin : moyen ≤ 1,5 °C, max ≤ 5 °C | qualité du capteur amateur, conversion °F → °C **et** fuseau horaire |
| `assert_daily_completeness` | singulier | ≥ 95 % des relevés attendus par jour (selon le pas nominal) | journées incomplètes (warn) |
| `assert_no_future_observations` | singulier | pas de relevé postérieur à l'extraction | erreur de fuseau |

## Résultats

```
dbt build  →  PASS=102  WARN=0  ERROR=0  (2 seeds, 10 modèles, 90 tests)
             (15 tables RAW synchronisées par Airbyte)
dbt source freshness  →  15/15 PASS
```

Valeurs mesurées par les tests métier :
* Cohérence La Madeleine / Lille-Lesquin : **60 heures appariées, écart moyen 0,47 °C,
  max 1,69 °C**. Sans la conversion d'heure locale (décalage 0 h), l'écart moyen serait
  de 1,68 °C → le test échouerait : il protège la conversion de fuseau.
* Plus grand trou de série : 27 min (Ichtegem, 03/10) < seuil de 30 min.
* Complétude : Ichtegem 284 à 288 relevés / jour sur 288 attendus (≥ 98,6 %).

## Anomalies identifiées et corrections

| # | Anomalie | Détection | Correction |
|---|---|---|---|
| 1 | Libellés de vent longs `North`, `South`, `East`, `West` mélangés aux codes `N`, `S`... (390 relevés) | profilage + test `accepted_values` sur la rose des 16 vents | référentiel `wind_direction_cardinals` (seed) : libellé brut → code normalisé + degrés ; test `relationships` pour détecter tout futur libellé inconnu |
| 2 | Heures WU en heure locale, InfoClimat en UTC | corrélation avec la station voisine (cf. étape 2) | fuseau IANA par station, conversion en intermediate ; test de cohérence entre stations |
| 3 | Ligne vide sous l'en-tête de chaque onglet Excel (14 lignes) | comptage RAW vs relevés | filtrée en staging (`Time` non nul) |
| 4 | Valeurs texte avec unités impériales et espace insécable | profilage | `parse_numeric` + conversions métriques |
| 5 | `nebulosite` = `""` (chaîne vide) chez InfoClimat | profilage | `""` → NULL avant cast |
| 6 | Direction du vent absente (65 WU, 23 InfoClimat) | test `not_null` conditionnel | conservée à NULL (vent calme / non transmis), documentée ; le test vérifie qu'aucune direction **renseignée** n'est perdue |
| 7 | Cumul de pluie La Madeleine remis à zéro **à 08:00** locale, pas à minuit | test de monotonie exploratoire | documenté dans la colonne `precip_accum_mm` (« depuis la dernière remise à zéro ») pour éviter une mauvaise agrégation journalière |
| 8 | Test de plage sur les degrés du référentiel en échec (2 lignes) : `inclusive: false` excluait aussi 0° (Nord) | échec du test | **erreur du test, pas de la donnée** → remplacé par `degrees >= 0 and degrees < 360` |
| 9 | Au 2e `dbt build`, échec « relation already exists » sur la table de faits | build relancé deux fois | nom de contrainte UNIQUE fixe en collision avec la table temporaire `__dbt_tmp` → nom laissé à PostgreSQL |
| 10 | Connecteur Airbyte File : onglets Excel fusionnés, date perdue | synchro de test + lecture du code du connecteur | connecteur Google Sheets, 1 flux par onglet (cf. étape 1) |
| 11 | 2e synchro Airbyte bloquée par les vues DBT dépendant de `raw` | échec de la synchro | staging matérialisé en tables (cf. étape 2) |

Limite connue, non corrigeable en aval : les stations non professionnelles
(La Madeleine, Armentières, Hazebrouck) mesurent des vents moyens très faibles
(~1 km/h en moyenne contre 13,9 km/h à Lille-Lesquin) et La Madeleine indique un vent
de NNW/NW dans 93 % des relevés → anémomètres probablement abrités. Signalé aux Data
Scientists : à utiliser avec prudence comme variable de modèle.

## Documentation et lineage

* Descriptions de toutes les sources, modèles et colonnes de marts dans les fichiers
  `_*.yml` + blocs de documentation (`models/docs.md`, page d'accueil `__overview__`).
* Génération : `make docs` (`dbt docs generate` → `dbt/target/index.html`, `catalog.json`).
* Consultation : `make docs-serve` → **http://localhost:8081** ; le graphe de lineage
  (bouton en bas à droite) montre `raw` → seeds → staging → intermediate → marts.
* Maintien à jour : la doc est générée depuis le code ; contrats et tests échouent si
  une colonne documentée disparaît ou change de type.
