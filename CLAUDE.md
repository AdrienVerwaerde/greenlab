# CLAUDE.md — GreenLab / Forecast 2.0 (OpenClassrooms "TP1 - Projet GreenLab")

Context file for future sessions. Read this first; details live in `docs/`.

## The assignment
- Brief: `TP1 - Projet GreenLab.pdf` + `TP - Projet Forecast - soutenance.pdf` (Google Drive folder
  `1aS9FhrynH3vWmKHAaKOFyAvA-2zULjWm`, public). Role: data engineer at GreenLab (renewable
  electricity cooperative, Hauts-de-France). Build an **ELT pipeline**: Airbyte → PostgreSQL → DBT,
  weather data for the Data Scientists' demand-forecast models (they use AWS SageMaker).
- "Keep all information from the sources", RAW kept untransformed, star schema in marts,
  amateur-station metadata in a dedicated dimension (`dim_weather_stations`).
- Steps: 0 env · 1 Airbyte · 2 DBT · 3 indexes/constraints · 4 tests + docs · 5 AWS research
  (RDS, ECS, CloudWatch — documentation only, no deployment) · 6 slide deck.
- Oral presentation ("soutenance"): week of **4 January 2027**, 30 min (15 min presentation incl.
  Airbyte/DBT demo, 10 min challenge by the evaluator playing Enzo, 5 min debrief).
- Deliverables: deck with (1) DB schema, (2) process flowchart collect→transform→store→test,
  (3) architecture diagram, (4) Airbyte + DBT screenshots incl. DBT lineage graph,
  (5) report on data access time + data quality, (6) AWS screenshot. Zip named
  `Titre_du_module_nom_prenom`, files `Nom_Prenom_n°_nom du livrable_date`.
- The user writes to Claude in English; **all project docs are written in French** (course language).

## Status (as of 2026-12-03)
| Step | Status |
|---|---|
| 0 Environment | done |
| 1 Airbyte | done — 3 connections, 15 RAW tables, all synced by Airbyte |
| 2 DBT | done — 4 950 observations, 6 stations |
| 3 Optimisation/security | done |
| 4 Tests + docs | done — `dbt build` PASS=102, freshness 15/15 |
| 5 AWS research | **not started** |
| 6 Presentation | **not started** (screenshots for deliverable 4 already in `docs/TP1/screens/`) |

Repo pushed to `git@github.com:AdrienVerwaerde/greenlab.git` (branch `main`).

## Data sources
| Source | Format | Stations | Step |
|---|---|---|---|
| InfoClimat `Data_Source1_011024-071024.json` (S3 HTTPS, `.../922_Data+Engineer/922_P8/`) | 1 nested JSON doc; values as text; `dh_utc` in **UTC** | 07015 Lille-Lesquin (synop, hourly, extra fields visibility/clouds/snow/WMO code), 00052 Armentières, 000R5 Bergues, STATIC0010 Hazebrouck (10 min) | 05/10→07/10/2024 |
| Weather Underground Ichtegem BE (IICHTE19) & La Madeleine FR (ILAMAD25) | Excel, **1 sheet per day named DDMMYY** (date only in sheet name), imperial units as text with NBSP (`"53.4 °F"`), times in **local time** (CEST) | 5 min | 01/10→07/10/2024 |

Amateur station metadata (from the PDF) is in seed `dbt/seeds/weather_underground_stations.csv`.

## Architecture
- `docker-compose.yml`: `postgres` (16-alpine, port 5432, volume `pgdata`), `pgadmin` (profile `ui`, :5050),
  `dbt` (profile `tools`, image `greenlab-tools` = Python 3.12 + dbt-core 1.12 + dbt-postgres 1.11),
  `dbt-docs` (profile `docs`, http://localhost:8081).
- DB `greenlab`, schemas: `raw` (Airbyte), `staging` (**tables**), `intermediate` (views),
  `marts` (tables), `seeds`, `dbt_test__audit`. Roles (created in `docker/postgres/init/01_init.sh`):
  `airbyte_user` (writes raw), `dbt_user` (reads raw, owns DBT schemas), `ds_reader` (read-only marts).
- Airbyte **2.6.0** via **abctl v0.30.4** (binary in `~/.local/bin/abctl`, kind cluster
  `airbyte-abctl-control-plane`), UI http://localhost:8000, login: `abctl local credentials`.
- Marts star schema: `fct_weather_observations` (grain station × `observed_at_utc`, PK `observation_id`
  md5, FKs `station_id` → `dim_weather_stations`, `date_key` (local date, YYYYMMDD) → `dim_date`),
  enforced DBT contracts, indexes: UNIQUE(station_id, observed_at_utc) + BRIN(date_key) + BRIN(observed_at_utc).

## Commands
```bash
make up build-tools deps     # postgres + dbt image + dbt_utils
make airbyte-setup           # create/update Airbyte objects via API + run all syncs (idempotent)
make build                   # dbt seeds + models + tests
make docs-serve              # dbt docs + lineage on :8081 (recreates the container)
make freshness | make benchmark | make psql
make load-raw-dev            # DEV FALLBACK ONLY: loads raw without Airbyte, same table format
```
`airbyte/setup_airbyte.py --only infoclimat|wu_ichtegem|wu_la_madeleine [--sync]` for one connection
(env from `source scripts/airbyte_env.sh`; see the Makefile target for the docker run line).

## Non-obvious decisions & gotchas (all verified, documented in docs/)
1. **Airbyte File connector can't ingest the WU Excel files**: v0.6.1 reads xlsx via a function that
   concatenates all sheets, drops sheet names, ignores `reader_options.sheet_name`; row order is not
   preserved either (checked via `_airbyte_raw_id`) → date lost. Solution chosen by the user:
   **Google Sheets connector** (1 stream per sheet) + connection prefix `wu_ichtegem_` /
   `wu_la_madeleine_` → tables `raw.wu_<station>_<DDMMYY>`. New days = add to the `sheets` list in
   `airbyte/connectors/sources_weather_underground.json` and to var `weather_underground_sheet_days`
   in `dbt/dbt_project.yml` (sources yml lists the tables too).
2. Google side: native Google Sheets in the user's Drive (IDs in
   `sources_weather_underground.json`; uploaded .xlsx with `rtpof=true` URLs are NOT readable by the
   Sheets API). Service account `account@greenlab-516609.iam.gserviceaccount.com`, key at
   `secrets/gsheets-sa.key.json` (git-ignored, chmod 600 — never print or commit it). Only the
   Sheets API is enabled (Drive API is not). Sheets show time as `12:04 AM`; `::time` handles it.
3. **Airbyte → Postgres networking on Linux**: `host.docker.internal` does not resolve inside kind;
   use the gateway of Docker network `kind` (172.19.0.1). `scripts/airbyte_env.sh` computes it
   (`AIRBYTE_DB_HOST`) and exports Airbyte API client id/secret + `AIRBYTE_DB_PASSWORD` from `.env`.
4. **Staging must be tables, not views**: Airbyte Overwrite does `DROP TABLE` + `RENAME`; DBT views
   depending on raw tables made the 2nd sync fail. Don't switch staging back to views; don't enable
   the destination's "drop CASCADE" option.
5. Airbyte's Postgres destination sanitizes column names: non-alphanumeric → `_`
   (`Dew Point` → `Dew_Point`, `Precip. Rate.` → `Precip__Rate_`).
6. WU times are local time: verified by correlation La Madeleine vs Lille-Lesquin (best at UTC+2,
   r=0.991, MAE 0.52 °C). Timezone per station in the seed (`Europe/Paris`, `Europe/Brussels`);
   UTC conversion happens in `int_weather_observations__unioned`.
7. Data quirks handled: wind labels `North/South/East/West` mixed with `N/S/...` (seed
   `wind_direction_cardinals`), blank row under each sheet header, `""` → NULL (InfoClimat
   `nebulosite`), La Madeleine rain accumulation resets at **08:00 local** (documented on
   `precip_accum_mm`), max gap 27 min at Ichtegem. Non-pro stations have very low wind speeds
   (sheltered anemometers) — documented limitation, not fixed.
8. DBT: don't give fixed names to constraints (index names are schema-unique in Postgres → collision
   with `__dbt_tmp` on rebuild). Always run `dbt build` twice to check idempotence. Generic test args
   go under `arguments:` (dbt ≥1.10 syntax). FK constraints use `to: ref(...)` (adds DAG edges).
9. `dbt clean` deletes `target/` while `dbt-docs` serves it → "connection reset"; `make docs-serve`
   recreates the container.
10. Files created by containers in `dbt/target`, `dbt/dbt_packages`, `data/` are root-owned.
11. `make benchmark` simulates 1 M rows (20 stations × 1 year) — results in `docs/etape3_optimisation.md`
    (Q1 36→2.8 ms, Q3 36→5 ms; BRIN date_key 24 kB vs B-tree 7.2 MB).

## Docs map (French)
`README.md` (overview, mermaid architecture + ER diagram) · `docs/etape0_environnement.md` ·
`docs/etape1_airbyte.md` (config, incidents table) · `docs/etape2_dbt.md` (layers, lineage mermaid,
unit/timezone harmonisation) · `docs/etape3_optimisation.md` (constraints, indexes, benchmark,
security) · `docs/etape4_qualite.md` (test inventory, results, anomalies table) ·
`docs/journal_de_bord.md` (logbook — append new entries) · `docs/TP1/screens/` (Airbyte + DBT
screenshots for deliverable 4).

## Secrets / never commit
`.env` (DB passwords), `secrets/` (Google key), `data/`, `dbt/target/`. Don't show Airbyte
credentials, `.env` or the key in screenshots.

## Next steps
1. Step 5: AWS research doc (`docs/etape5_aws.md`): Amazon RDS (PostgreSQL), ECS (DBT as scheduled
   Fargate task, logs to CloudWatch via awslogs), backups (automated snapshots, PITR), CloudWatch
   monitoring/alarms, Airbyte on AWS, Secrets Manager, SSL `verify-full`.
2. Step 6: slide deck — flowchart (collect→transform→store→test), reporting on data access time
   (sync ~45 s–1 min 30 per connection, `dbt build` ~15 s, hourly schedule ⇒ data ≤ ~1 h old) and
   quality (102 checks, freshness, anomalies), screenshots, AWS screenshot (deliverable 6).
3. Final zip with the deliverable naming convention.
