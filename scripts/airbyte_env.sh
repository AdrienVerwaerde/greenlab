#!/usr/bin/env bash
# À sourcer avant airbyte/setup_airbyte.py :  source scripts/airbyte_env.sh
# Exporte les identifiants API d'Airbyte (abctl), le mot de passe airbyte_user (.env)
# et l'adresse à laquelle les pods Airbyte joignent le PostgreSQL du docker compose.

CREDS=$(abctl local credentials 2>&1 | sed 's/\x1b\[[0-9;]*m//g')
export AIRBYTE_CLIENT_ID=$(echo "$CREDS" | grep -i "Client-Id" | awk '{print $NF}')
export AIRBYTE_CLIENT_SECRET=$(echo "$CREDS" | grep -i "Client-Secret" | awk '{print $NF}')

export AIRBYTE_DB_PASSWORD=$(grep '^AIRBYTE_DB_PASSWORD=' "$(dirname "${BASH_SOURCE[0]}")/../.env" | cut -d= -f2-)

# Passerelle du réseau Docker "kind" = hôte vu depuis le cluster Airbyte (Linux)
export AIRBYTE_DB_HOST=$(docker network inspect kind -f '{{range .IPAM.Config}}{{if .Gateway}}{{if not (eq (len .Gateway) 0)}}{{.Gateway}} {{end}}{{end}}{{end}}' | tr ' ' '\n' | grep -E '^[0-9]+\.' | head -1)

echo "Airbyte client id: ${#AIRBYTE_CLIENT_ID} car. | PostgreSQL vu depuis Airbyte: ${AIRBYTE_DB_HOST}"
