SHELL := /bin/bash

DC   := docker compose
DBT  := $(DC) --profile tools run --rm -T dbt
PSQL := $(DC) exec -T postgres sh -c 'psql -U "$$POSTGRES_USER" -d "$$POSTGRES_DB"'

.PHONY: airbyte-setup up down build-tools psql load-raw-dev deps seed run test build docs docs-serve freshness benchmark clean

up:            ## Démarre PostgreSQL
	$(DC) up -d postgres

down:          ## Arrête la stack (les données restent dans le volume)
	$(DC) --profile tools --profile docs --profile ui down

build-tools:   ## Construit l'image DBT
	$(DC) --profile tools build dbt

psql:          ## Console SQL (admin)
	$(DC) exec postgres sh -c 'psql -U "$$POSTGRES_USER" -d "$$POSTGRES_DB"'

load-raw-dev:  ## SECOURS : charge raw sans Airbyte (même format de tables)
	$(DC) --profile tools run --rm -T --entrypoint python dbt /usr/app/scripts/load_raw_dev.py

airbyte-setup: ## Configure Airbyte (API) et lance les synchros ; clé Google dans secrets/gsheets-sa.key.json
	. scripts/airbyte_env.sh && docker run --rm --network host \
	  -v "$$PWD/airbyte:/app/airbyte:ro" -v "$$PWD/secrets:/secrets:ro" \
	  -e GSHEETS_SA_KEY_FILE=/secrets/gsheets-sa.key.json \
	  -e AIRBYTE_CLIENT_ID -e AIRBYTE_CLIENT_SECRET -e AIRBYTE_DB_PASSWORD -e AIRBYTE_DB_HOST \
	  --entrypoint python greenlab-tools -I /app/airbyte/setup_airbyte.py --sync

deps:
	$(DBT) deps

seed:
	$(DBT) seed

run:
	$(DBT) run

test:
	$(DBT) test

build:         ## seeds + modèles + tests, dans l'ordre du DAG
	$(DBT) build

freshness:
	$(DBT) source freshness

docs:          ## Génère la documentation + lineage
	$(DBT) docs generate

docs-serve: docs  ## Sert la doc sur http://localhost:8081
	$(DC) --profile docs up -d --force-recreate dbt-docs  # recréé : 'dbt clean' supprime target/ servi par le conteneur

benchmark:     ## Mesure l'apport des index (volumétrie simulée)
	$(PSQL) < scripts/benchmark_indexes.sql

clean:
	$(DBT) clean
