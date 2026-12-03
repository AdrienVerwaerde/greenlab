# Étape 0 - Préparer l'environnement de travail

## Objectif
Disposer d'un socle reproductible : PostgreSQL, Airbyte et un environnement d'exécution DBT.

## Choix techniques

| Composant | Choix | Justification |
|---|---|---|
| Conteneurs | Docker 29 + Docker Compose v5 | Environnement identique en local et sur AWS (ECS). |
| Base | `postgres:16-alpine` (Docker Compose) | Version stable, image légère, équivalente à Amazon RDS PostgreSQL 16. Volume nommé `pgdata` : les données survivent aux redémarrages. |
| Client SQL | `psql` (dans le conteneur) + pgAdmin 4 (profil `ui`, http://localhost:5050) | Vérification de la connexion et des tables. |
| DBT | Image maison `greenlab-tools` (Python 3.12, **dbt-core 1.12**, **dbt-postgres 1.11**) | Versions figées dans `docker/tools/requirements.txt` : même version pour tous les développeurs et en production (tâche ECS). Pas d'installation Python sur le poste. |
| Airbyte | **abctl** (installeur officiel, Airbyte ≥ 1.0) | Depuis la v1.0 (août 2024) Airbyte n'est plus distribué en Docker Compose : `abctl` déploie Airbyte dans un cluster Kubernetes léger (kind) **qui tourne lui-même dans Docker**. C'est la méthode supportée aujourd'hui ; l'ancien `docker-compose.yml` d'Airbyte (≤ 0.63) n'est plus maintenu. |

## Mise en place

```bash
# 1. Secrets (jamais committés : .env est dans .gitignore)
cp .env.example .env && vi .env

# 2. PostgreSQL
docker compose up -d postgres
docker compose exec postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "\dn"'

# 3. Image DBT et vérification de la connexion
docker compose --profile tools build dbt
docker compose --profile tools run --rm dbt debug      # "All checks passed!"
docker compose --profile tools run --rm dbt deps       # installe dbt_utils

# 4. Airbyte (abctl v0.30.4 -> Airbyte 2.6.0)
#    L'installeur officiel copie abctl dans /usr/local/bin (sudo) ; sans sudo, copier
#    le binaire de la release GitHub dans ~/.local/bin (checksum vérifié).
curl -LsfS https://get.airbyte.com | bash -
abctl local install                                       # ~7 min sur la machine de dev
abctl local credentials                                   # identifiants UI + API
# UI : http://localhost:8000
```

Prérequis Airbyte : 4 CPU / 8 Go de RAM recommandés (la machine de dev : 16 CPU / 31 Go).

## Initialisation de la base (`docker/postgres/init/01_init.sh`)

Exécuté automatiquement au premier démarrage du volume :

| Schéma | Propriétaire | Usage |
|---|---|---|
| `raw` | `airbyte_user` | Données brutes déposées par Airbyte |
| `staging`, `intermediate`, `marts`, `seeds` | `dbt_user` | Couches DBT |
| `dbt_test__audit` | `dbt_user` | Lignes en échec des tests DBT (`store_failures`) |

| Rôle | Droits |
|---|---|
| `airbyte_user` | écrit dans `raw` (+ crée `airbyte_internal`) |
| `dbt_user` | lit `raw`, possède les couches DBT |
| `ds_reader` | **lecture seule** sur `marts` (`default_transaction_read_only = on`) |

## Vérifications effectuées

* Airbyte : `abctl local install` → *Airbyte installation complete*, UI accessible
  (HTTP 200 sur http://localhost:8000), API publique accessible avec les identifiants
  `abctl local credentials`.
* Réseau Airbyte → PostgreSQL : sous Linux, les pods du cluster kind joignent le
  PostgreSQL du docker compose via la **passerelle du réseau Docker `kind`**
  (`172.19.0.1:5432`), pas via `host.docker.internal` (cf. étape 1).
* `dbt debug` : connexion OK avec `dbt_user`.
* `\dn+` : schémas et privilèges conformes au tableau ci-dessus.
* `\du` : 3 rôles applicatifs sans privilège superutilisateur.
