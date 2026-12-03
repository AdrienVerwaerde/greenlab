#!/bin/bash
# Initialisation de la base GreenLab (exécuté une seule fois, au premier démarrage du volume).
#
# Principe du moindre privilège :
#   airbyte_user : écrit uniquement les données brutes (schémas raw + airbyte_internal)
#   dbt_user     : lit raw, possède staging / intermediate / marts
#   ds_reader    : lecture seule sur marts (Data Scientists, SageMaker)
set -euo pipefail

psql -v ON_ERROR_STOP=1 \
     --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
     -v airbyte_pwd="$AIRBYTE_DB_PASSWORD" \
     -v dbt_pwd="$DBT_DB_PASSWORD" \
     -v ds_pwd="$DS_READER_PASSWORD" \
     -v db="$POSTGRES_DB" <<'EOSQL'
-- Rôles applicatifs
CREATE ROLE airbyte_user LOGIN PASSWORD :'airbyte_pwd';
CREATE ROLE dbt_user     LOGIN PASSWORD :'dbt_pwd';
CREATE ROLE ds_reader    LOGIN PASSWORD :'ds_pwd';

REVOKE ALL ON DATABASE :"db" FROM PUBLIC;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT CONNECT ON DATABASE :"db" TO airbyte_user, dbt_user, ds_reader;
-- Airbyte (destination Postgres v2+) crée lui-même le schéma airbyte_internal
GRANT CREATE ON DATABASE :"db" TO airbyte_user;

-- Couche RAW : alimentée par Airbyte, jamais modifiée par DBT
CREATE SCHEMA IF NOT EXISTS raw AUTHORIZATION airbyte_user;
GRANT USAGE ON SCHEMA raw TO dbt_user;
ALTER DEFAULT PRIVILEGES FOR ROLE airbyte_user IN SCHEMA raw
    GRANT SELECT ON TABLES TO dbt_user;

-- Couches DBT
CREATE SCHEMA IF NOT EXISTS staging      AUTHORIZATION dbt_user;
CREATE SCHEMA IF NOT EXISTS intermediate AUTHORIZATION dbt_user;
CREATE SCHEMA IF NOT EXISTS marts        AUTHORIZATION dbt_user;
CREATE SCHEMA IF NOT EXISTS seeds        AUTHORIZATION dbt_user;
CREATE SCHEMA IF NOT EXISTS dbt_test__audit AUTHORIZATION dbt_user;

-- Exposition aux Data Scientists : lecture seule sur marts
GRANT USAGE ON SCHEMA marts TO ds_reader;
ALTER DEFAULT PRIVILEGES FOR ROLE dbt_user IN SCHEMA marts
    GRANT SELECT ON TABLES TO ds_reader;
ALTER ROLE ds_reader SET default_transaction_read_only = on;
ALTER ROLE ds_reader SET search_path = marts;
EOSQL
