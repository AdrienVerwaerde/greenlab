"""Chargement RAW de secours / développement.

ATTENTION : ce script NE remplace PAS Airbyte (Étape 1). Il sert uniquement à :
  - développer et tester le projet DBT quand Airbyte n'est pas disponible ;
  - reproduire à l'identique le contrat des tables RAW attendu par DBT.

Il reproduit le format de sortie de la destination PostgreSQL d'Airbyte :
  - aucune transformation des valeurs (texte brut, unités incluses : "53.4 °F") ;
  - colonnes techniques _airbyte_raw_id, _airbyte_extracted_at, _airbyte_meta,
    _airbyte_generation_id ;
  - un flux (stream) = une table, nommée comme le flux configuré dans Airbyte :
      raw.infoclimat                       (fichier JSON, 1 ligne = 1 document)
      raw.wu_<station>_<DDMMYY>           (1 onglet Excel = 1 journée = 1 flux)

Usage (depuis la racine du projet) :
    docker compose --profile tools run --rm --entrypoint python dbt \
        /usr/app/scripts/load_raw_dev.py [--only-wu]
"""

from __future__ import annotations

import datetime as dt
import json
import os
import pathlib
import re
import sys
import uuid

import openpyxl
import psycopg2
import requests
from psycopg2.extras import Json

BASE_URL = "https://s3.eu-west-1.amazonaws.com/course.oc-static.com/projects/922_Data+Engineer/922_P8"
SOURCES = {
    "infoclimat": f"{BASE_URL}/Data_Source1_011024-071024.json",
    "wu_ichtegem": f"{BASE_URL}/Weather+Underground+-+Ichtegem%2C+BE.xlsx",
    "wu_la_madeleine": f"{BASE_URL}/Weather+Underground+-+La+Madeleine%2C+FR.xlsx",
}
DATA_DIR = pathlib.Path(os.environ.get("DATA_DIR", "/usr/app/data"))
AIRBYTE_COLS = """
    _airbyte_raw_id        uuid        not null,
    _airbyte_extracted_at  timestamptz not null,
    _airbyte_meta          jsonb       not null,
    _airbyte_generation_id bigint
"""


def download(name: str, url: str) -> pathlib.Path:
    suffix = ".json" if url.endswith(".json") else ".xlsx"
    path = DATA_DIR / f"{name}{suffix}"
    resp = requests.get(url, timeout=60)
    resp.raise_for_status()
    path.write_bytes(resp.content)
    print(f"downloaded {url} -> {path} ({len(resp.content)} bytes)")
    return path


def airbyte_values(extracted_at: dt.datetime) -> tuple:
    return (str(uuid.uuid4()), extracted_at, Json({"changes": [], "sync_id": 0}), 0)


def load_infoclimat(cur, path: pathlib.Path, extracted_at: dt.datetime) -> None:
    doc = json.loads(path.read_text(encoding="utf-8"))
    cur.execute("drop table if exists raw.infoclimat")
    cur.execute(
        f"""create table raw.infoclimat (
            status text, errors jsonb, data jsonb, stations jsonb,
            metadata jsonb, hourly jsonb, {AIRBYTE_COLS})"""
    )
    cur.execute(
        "insert into raw.infoclimat values (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)",
        (
            doc.get("status"),
            Json(doc.get("errors")),
            Json(doc.get("data")),
            Json(doc.get("stations")),
            Json(doc.get("metadata")),
            Json(doc.get("hourly")),
            *airbyte_values(extracted_at),
        ),
    )
    print("raw.infoclimat: 1 document")


def load_weather_underground(cur, prefix: str, path: pathlib.Path, extracted_at: dt.datetime) -> None:
    wb = openpyxl.load_workbook(path, read_only=True)
    for ws in wb.worksheets:
        rows = list(ws.iter_rows(values_only=True))
        header, body = rows[0], rows[1:]
        table = f"raw.{prefix}_{ws.title}"
        # Noms de colonnes assainis comme le fait la destination PostgreSQL d'Airbyte
        # (caractère non alphanumérique -> "_"). Valeurs conservées telles quelles.
        names = [re.sub(r"[^A-Za-z0-9_]", "_", h) for h in header]
        col_defs = ", ".join(f'"{n}" {"numeric" if n == "UV" else "text"}' for n in names)
        cur.execute(f"drop table if exists {table}")
        cur.execute(f"create table {table} ({col_defs}, {AIRBYTE_COLS})")
        placeholders = ", ".join(["%s"] * (len(header) + 4))
        for row in body:
            if all(v is None for v in row):
                continue  # Airbyte n'émet pas les lignes entièrement vides
            values = [v.isoformat() if isinstance(v, dt.time) else v for v in row]
            cur.execute(f"insert into {table} values ({placeholders})", (*values, *airbyte_values(extracted_at)))
        print(f"{table}: {sum(1 for r in body if any(v is not None for v in r))} rows")


def main() -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    conn = psycopg2.connect(
        host=os.environ.get("DBT_HOST", "postgres"),
        port=int(os.environ.get("DBT_PORT", 5432)),
        dbname=os.environ["DBT_DBNAME"],
        user=os.environ["RAW_DB_USER"],
        password=os.environ["RAW_DB_PASSWORD"],
    )
    extracted_at = dt.datetime.now(dt.timezone.utc)
    only_wu = "--only-wu" in sys.argv  # InfoClimat déjà synchronisé par Airbyte
    with conn, conn.cursor() as cur:
        if not only_wu:
            load_infoclimat(cur, download("infoclimat", SOURCES["infoclimat"]), extracted_at)
        for prefix in ("wu_ichtegem", "wu_la_madeleine"):
            load_weather_underground(cur, prefix, download(prefix, SOURCES[prefix]), extracted_at)
    conn.close()


if __name__ == "__main__":
    main()
