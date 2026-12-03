# GreenLab - Forecast 2.0 : pipeline ELT de données météorologiques

Pipeline **ELT** qui ingère des relevés de stations météo complémentaires (réseau
**InfoClimat** et stations amateurs **Weather Underground**), les transforme et les
fiabilise dans **PostgreSQL** pour les modèles de prévision de la demande d'électricité
des Data Scientists de GreenLab.

```mermaid
flowchart LR
    subgraph Sources
        A1[InfoClimat<br/>JSON - 4 stations<br/>pas 10 min / 1 h]
        A2[Weather Underground<br/>Excel - Ichtegem BE<br/>pas 5 min]
        A3[Weather Underground<br/>Excel - La Madeleine FR<br/>pas 5 min]
    end
    subgraph Airbyte["Airbyte 2.6 (abctl)"]
        S[Source File - JSON HTTPS]
        G[Source Google Sheets<br/>1 flux par onglet]
    end
    subgraph PG["PostgreSQL 16 (Docker)"]
        R[(raw)]
        ST[(staging<br/>tables)]
        I[(intermediate<br/>vues)]
        M[(marts<br/>étoile)]
    end
    subgraph DBT["DBT Core (Docker)"]
        T[modèles SQL<br/>tests - docs]
    end
    A1 --> S -->|Full refresh / Overwrite<br/>toutes les heures| R
    A2 & A3 --> G --> R
    R --> T --> ST --> I --> M
    M -->|rôle ds_reader<br/>lecture seule| DS[Data Science<br/>SageMaker]
```

## Démarrage rapide

```bash
cp .env.example .env               # puis changer les mots de passe
make up build-tools deps           # PostgreSQL + image DBT + package dbt_utils
# Ingestion : Airbyte (abctl local install, puis docs/etape1_airbyte.md)
make airbyte-setup                 # destination + sources + connexions + synchros
#   ou, en secours / développement uniquement :
make load-raw-dev
make build                         # seeds + modèles + 90 tests
make docs-serve                    # documentation + lineage : http://localhost:8081
make benchmark                     # mesure de l'apport des index
```

## Organisation du dépôt

| Chemin | Contenu |
|---|---|
| `docker-compose.yml` | PostgreSQL, pgAdmin (profil `ui`), DBT (profil `tools`), doc DBT (profil `docs`) |
| `docker/postgres/init/` | Création des schémas et des rôles (moindre privilège) |
| `docker/tools/` | Image DBT Core 1.12 + dbt-postgres |
| `airbyte/connectors/` | Configuration Airbyte en JSON (sources, destination, connexion) |
| `airbyte/setup_airbyte.py` | Création des objets Airbyte et lancement des synchros via l'API publique |
| `scripts/airbyte_env.sh` | Variables d'accès à Airbyte (identifiants abctl, hôte PostgreSQL vu depuis kind) |
| `dbt/` | Projet DBT : `models/staging`, `models/intermediate`, `models/marts`, `seeds`, `tests`, `macros` |
| `scripts/load_raw_dev.py` | Chargement RAW de **secours** reproduisant le format Airbyte (développement) |
| `scripts/benchmark_indexes.sql` | Benchmark des index sur volumétrie simulée |
| `docs/` | Documentation par étape et journal de bord |

## Documentation

* [Étape 0 - Environnement de travail](docs/etape0_environnement.md)
* [Étape 1 - Ingestion avec Airbyte](docs/etape1_airbyte.md)
* [Étape 2 - Transformation avec DBT](docs/etape2_dbt.md)
* [Étape 3 - Optimisation et sécurisation du schéma](docs/etape3_optimisation.md)
* [Étape 4 - Tests de qualité et documentation](docs/etape4_qualite.md)
* [Journal de bord](docs/journal_de_bord.md)

## Modèle de données (marts)

```mermaid
erDiagram
    dim_weather_stations ||--o{ fct_weather_observations : "station_id"
    dim_date ||--o{ fct_weather_observations : "date_key"
    dim_weather_stations {
        varchar station_id PK
        text station_name
        text network
        text station_type
        numeric latitude
        numeric longitude
        numeric elevation_m
        text city
        text country_code
        text timezone
        text hardware
        text software
        text license
        smallint nominal_interval_minutes
    }
    dim_date {
        int date_key PK
        date full_date
        smallint year
        smallint month
        smallint day_of_week_iso
        boolean is_weekend
        text meteorological_season
    }
    fct_weather_observations {
        text observation_id PK
        varchar station_id FK
        int date_key FK
        timestamptz observed_at_utc
        timestamp observed_at_local
        numeric temperature_c
        numeric dew_point_c
        numeric humidity_pct
        numeric pressure_hpa
        numeric wind_speed_kmh
        numeric wind_gust_kmh
        numeric wind_direction_deg
        text wind_direction_cardinal
        numeric precip_1h_mm
        numeric precip_3h_mm
        numeric precip_rate_mm_h
        numeric precip_accum_mm
        numeric visibility_m
        numeric snow_depth_cm
        smallint cloud_cover_octas
        text present_weather_code
        smallint uv_index
        numeric solar_radiation_wm2
    }
```
