"""Configuration d'Airbyte "as code" via l'API publique (http://localhost:8000/api/public/v1).

Crée (ou réutilise, par nom) la destination PostgreSQL, les sources File et une connexion
par source, à partir des fichiers JSON de airbyte/connectors/. Idempotent.

Variables d'environnement :
    AIRBYTE_URL            (défaut http://localhost:8000)
    AIRBYTE_CLIENT_ID      } fournis par `abctl local credentials`
    AIRBYTE_CLIENT_SECRET  }
    AIRBYTE_DB_PASSWORD    mot de passe de airbyte_user (.env)
    AIRBYTE_DB_HOST        hôte PostgreSQL vu depuis Airbyte (cf. scripts/airbyte_env.sh)
    GSHEETS_SA_KEY_FILE    clé JSON du compte de service Google (sources Weather Underground)

Usage :
    python airbyte/setup_airbyte.py --only infoclimat --sync    # valider une seule source
    python airbyte/setup_airbyte.py --only wu_ichtegem --sync   # puis une station WU (Google Sheets)
    python airbyte/setup_airbyte.py --sync                      # tout créer + lancer les synchros

Pour les sources Google Sheets : GSHEETS_SA_KEY_FILE = chemin du fichier JSON de la clé
du compte de service Google (jamais committé, dossier secrets/).
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import time

import requests

CONNECTORS = pathlib.Path(__file__).parent / "connectors"
API = os.environ.get("AIRBYTE_URL", "http://localhost:8000").rstrip("/") + "/api/public/v1"


class Airbyte:
    def __init__(self) -> None:
        self.session = requests.Session()
        self._token_expiry = 0.0
        self._refresh_token()
        self.workspace_id = self.get("/workspaces")["data"][0]["workspaceId"]

    def _refresh_token(self) -> None:
        resp = requests.post(
            f"{API}/applications/token",
            json={
                "client_id": os.environ["AIRBYTE_CLIENT_ID"],
                "client_secret": os.environ["AIRBYTE_CLIENT_SECRET"],
                "grant-type": "client_credentials",
            },
            timeout=30,
        )
        resp.raise_for_status()
        self.session.headers["Authorization"] = f"Bearer {resp.json()['access_token']}"
        self._token_expiry = time.time() + 120  # jetons courts : on renouvelle souvent

    def _call(self, method: str, path: str, **kwargs):
        if time.time() > self._token_expiry:
            self._refresh_token()
        resp = self.session.request(method, f"{API}{path}", timeout=120, **kwargs)
        if not resp.ok:
            raise RuntimeError(f"{method} {path} -> {resp.status_code}: {resp.text[:800]}")
        return resp.json() if resp.content else {}

    def get(self, path: str, **params):
        return self._call("GET", path, params=params)

    def post(self, path: str, body: dict):
        return self._call("POST", path, json=body)

    def list_all(self, kind: str) -> list[dict]:
        return self.get(f"/{kind}", workspaceIds=self.workspace_id, limit=100)["data"]

    def ensure(self, kind: str, id_field: str, body: dict) -> str:
        for item in self.list_all(kind):
            if item["name"] == body["name"]:
                print(f"  = {kind[:-1]} '{body['name']}' déjà présent")
                return item[id_field]
        created = self.post(f"/{kind}", body)
        print(f"  + {kind[:-1]} '{body['name']}' créé")
        return created[id_field]


def strip_comments(obj):
    if isinstance(obj, dict):
        return {k: strip_comments(v) for k, v in obj.items() if not k.startswith("_")}
    if isinstance(obj, list):
        return [strip_comments(v) for v in obj]
    return obj


def load(name: str) -> dict:
    return json.loads((CONNECTORS / name).read_text(encoding="utf-8"))


def source_definitions() -> list[dict]:
    """Sources à configurer : InfoClimat (File/JSON) + 1 source Google Sheets par station WU.

    Chaque entrée : name, key (filtre --only), body de configuration, prefix et streams
    de la connexion associée.
    """
    infoclimat = strip_comments(load("source_infoclimat.json"))
    sources = [{
        "name": infoclimat["name"],
        "key": infoclimat["configuration"]["dataset_name"],
        "configuration": {"sourceType": infoclimat["sourceType"], **infoclimat["configuration"]},
        "prefix": "",
        "streams": [infoclimat["configuration"]["dataset_name"]],
    }]

    wu = load("sources_weather_underground.json")
    key_file = os.environ.get(wu["credentials_env"])
    for st in wu["stations"]:
        if st["spreadsheet_id"].startswith("<"):
            print(f"  ! {st['name']} : URL Google Sheets non renseignée, ignorée")
            continue
        if not key_file:
            print(f"  ! {st['name']} : variable {wu['credentials_env']} absente, ignorée")
            continue
        sources.append({
            "name": st["name"],
            "key": st["table_prefix"].rstrip("_"),
            "configuration": {
                "sourceType": wu["sourceType"],
                "spreadsheet_id": st["spreadsheet_id"],
                "credentials": {
                    "auth_type": "Service",
                    "service_account_info": pathlib.Path(key_file).read_text(encoding="utf-8"),
                },
                **wu["configuration"],
            },
            "prefix": st["table_prefix"],
            "streams": wu["sheets"],
        })
    return sources


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", help="infoclimat | wu_ichtegem | wu_la_madeleine")
    parser.add_argument("--sync", action="store_true", help="lancer les synchronisations et attendre")
    args = parser.parse_args()

    ab = Airbyte()
    print(f"workspace {ab.workspace_id}")

    dest = strip_comments(load("destination_postgres.json"))
    dest["configuration"]["password"] = os.environ["AIRBYTE_DB_PASSWORD"]
    # Linux : host.docker.internal n'est pas résolu dans le cluster kind d'abctl ;
    # utiliser la passerelle du réseau Docker "kind" (cf. docs/etape1_airbyte.md).
    dest["configuration"]["host"] = os.environ.get("AIRBYTE_DB_HOST", dest["configuration"]["host"])
    dest["configuration"]["destinationType"] = dest.pop("destinationType")
    dest["workspaceId"] = ab.workspace_id
    destination_id = ab.ensure("destinations", "destinationId", dest)
    # on réapplique la configuration (hôte / mot de passe) si la destination existait déjà
    ab._call("PATCH", f"/destinations/{destination_id}", json={"name": dest["name"], "configuration": dest["configuration"]})

    conn_settings = load("connection_settings.json")
    connections = []
    for src in source_definitions():
        if args.only and src["key"] != args.only:
            continue
        body = {"name": src["name"], "workspaceId": ab.workspace_id, "configuration": src["configuration"]}
        source_id = ab.ensure("sources", "sourceId", body)
        connection_id = ab.ensure(
            "connections",
            "connectionId",
            {
                "name": f"{src['name']} -> PostgreSQL raw",
                "sourceId": source_id,
                "destinationId": destination_id,
                "namespaceDefinition": "destination",
                "prefix": src["prefix"],
                "status": "active",
                "schedule": {
                    "scheduleType": "cron",
                    "cronExpression": conn_settings["schedule"]["cronExpression"],
                },
                "nonBreakingSchemaUpdatesBehavior": "propagate_columns",
                "configurations": {
                    "streams": [{"name": s, "syncMode": "full_refresh_overwrite"} for s in src["streams"]]
                },
            },
        )
        connections.append((src["name"], connection_id))

    if not args.sync:
        return

    jobs = {}
    for name, connection_id in connections:
        try:
            jobs[name] = ab.post("/jobs", {"connectionId": connection_id, "jobType": "sync"})["jobId"]
        except RuntimeError as exc:  # une synchro déjà en cours renvoie une erreur 409
            print(f"  ! {name}: {exc}")
    while jobs:
        time.sleep(10)
        for name, job_id in list(jobs.items()):
            job = ab.get(f"/jobs/{job_id}")
            if job["status"] not in ("pending", "running", "incomplete"):
                print(f"  {job['status']:>9}  {name}  ({job.get('rowsSynced', '?')} lignes, {job.get('duration', '')})")
                del jobs[name]


if __name__ == "__main__":
    main()
