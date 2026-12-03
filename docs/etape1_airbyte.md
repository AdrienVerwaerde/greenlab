# Étape 1 - Récupérer les données météorologiques avec Airbyte

## Statut

| Source | Connecteur Airbyte | État |
|---|---|---|
| InfoClimat (JSON) | File (HTTPS) | ✅ synchronisé par Airbyte → `raw.infoclimat` ; synchros répétées OK |
| Weather Underground Ichtegem (Excel → Google Sheets) | Google Sheets | ✅ 7 flux → `raw.wu_ichtegem_<DDMMYY>` (1 899 lignes) |
| Weather Underground La Madeleine (Excel → Google Sheets) | Google Sheets | ✅ 7 flux → `raw.wu_la_madeleine_<DDMMYY>` (1 908 lignes) |

**Les 15 tables RAW sont alimentées par Airbyte** (3 connexions). Synchronisation
complète des 3 connexions puis `dbt build` : PASS=102, fraîcheur 15/15.
`scripts/load_raw_dev.py` reste disponible comme outil de développement uniquement.

## Installation

* **Airbyte 2.6.0** installé avec **`abctl` v0.30.4** (`abctl local install`, ~7 min) :
  cluster Kubernetes kind (`airbyte-abctl-control-plane`) dans Docker, UI sur
  http://localhost:8000, identifiants via `abctl local credentials`.
* Configuration **as code** par l'API publique d'Airbyte : `airbyte/setup_airbyte.py`
  (idempotent : réutilise les objets existants par nom).

```bash
source scripts/airbyte_env.sh          # identifiants API, mot de passe, hôte PostgreSQL
docker run --rm --network host -v "$PWD/airbyte:/app/airbyte:ro" \
  -v "$PWD/secrets:/secrets:ro" -e GSHEETS_SA_KEY_FILE=/secrets/gsheets-sa.key.json \
  -e AIRBYTE_CLIENT_ID -e AIRBYTE_CLIENT_SECRET -e AIRBYTE_DB_PASSWORD -e AIRBYTE_DB_HOST \
  --entrypoint python greenlab-tools -I /app/airbyte/setup_airbyte.py --only infoclimat --sync
# puis --only wu_ichtegem --sync, --only wu_la_madeleine --sync, ou --sync pour tout
```

Recommandation suivie : **une seule source d'abord** (InfoClimat) pour valider le flux
de bout en bout, puis une station Excel, puis le reste.

## Sources

| Source | Format | Contenu | Fréquence des relevés |
|---|---|---|---|
| InfoClimat (`Data_Source1_011024-071024.json`, S3 HTTPS) | JSON (1 document imbriqué) | Armentières (00052), Bergues (000R5), Hazebrouck (STATIC0010), Lille-Lesquin (07015, synop) ; 05/10 → 07/10/2024 | 10 min (static), 1 h (synop) |
| Weather Underground - Ichtegem, BE | Excel, **1 onglet par jour** (`011024` … `071024`) | Station IICHTE19 | 5 min |
| Weather Underground - La Madeleine, FR | Excel, 1 onglet par jour | Station ILAMAD25 | 5 min |

Particularités : la **date des relevés WU n'existe que dans le nom de l'onglet**
(colonne `Time` = heure seule) ; valeurs WU en texte avec unités impériales ; heures WU
locales (CEST), InfoClimat en UTC.

## Configuration (`airbyte/connectors/`)

### Destination - Postgres
| Paramètre | Valeur | Remarque |
|---|---|---|
| Hôte | passerelle du réseau Docker `kind` (ici `172.19.0.1`), port 5432 | **`host.docker.internal` n'est pas résolu dans le cluster kind sous Linux** (1re synchro en échec : *HikariPool - Connection is not available*). `scripts/airbyte_env.sh` calcule l'adresse. |
| Base / schéma | `greenlab` / **`raw`** | |
| Utilisateur | `airbyte_user` | droits limités à `raw` |
| SSL | désactivé en local | `verify-full` sur RDS |

### Source InfoClimat - File
`format: json`, `provider: HTTPS`, `dataset_name: infoclimat`. Le document JSON devient
**1 enregistrement**, objets imbriqués conservés en JSONB : aucune transformation.

### Sources Weather Underground - Google Sheets (1 source par station)
| Paramètre | Valeur |
|---|---|
| `spreadsheet_id` | URL du classeur converti en Google Sheets |
| `credentials` | compte de service Google (`auth_type: Service`, projet `greenlab-516609`), clé JSON dans `secrets/gsheets-sa.key.json` (ignoré par git, droits 600). API **Google Sheets** activée ; classeurs partagés en **lecture seule** avec le compte de service. |
| `names_conversion` | `false` : noms de colonnes d'origine |
| Préfixe de connexion | `wu_ichtegem_` / `wu_la_madeleine_` |
| Flux | 1 par onglet : `011024` … `071024` → tables `raw.wu_<station>_<DDMMYY>` |

**Pourquoi Google Sheets et pas le connecteur File pour l'Excel ?** Testé et analysé :
* le connecteur File (v0.6.1) lit l'Excel avec une fonction qui **parcourt tous les
  onglets, les concatène dans un seul flux et abandonne leur nom** ; l'option
  `reader_options.sheet_name` n'est pas prise en compte (vérifié dans le code du
  connecteur et par une synchro : 1 899 lignes, les 7 jours mélangés) ;
* l'ordre des lignes n'est pas conservé non plus (vérifié en triant sur
  `_airbyte_raw_id`) : impossible de reconstituer les journées après coup ;
* → **la date serait perdue**. Le connecteur Google Sheets crée un flux par onglet :
  le nom de l'onglet (la date) est conservé dans le nom de la table, sans aucune
  transformation des valeurs.

### Connexions
| Paramètre | Valeur | Justification |
|---|---|---|
| Mode | **Full refresh / Overwrite** | sources sans curseur incrémental ; pas de doublons. DBT dédoublonne quand même sur `_airbyte_extracted_at`. |
| Fréquence | **toutes les heures** (cron `0 0 * * * ?`) | relevés toutes les 5 à 60 min, besoin métier quotidien |
| Namespace | destination (`raw`) | |
| Changement de schéma | propagation des nouvelles colonnes | conserver toutes les informations |

## Tables RAW obtenues (contrat avec DBT)

Colonnes techniques ajoutées par la destination : `_airbyte_raw_id`,
`_airbyte_extracted_at` (fraîcheur + déduplication), `_airbyte_meta`, `_airbyte_generation_id`.

* `raw.infoclimat` (Airbyte) : `status`, `errors`, `data`, `metadata`, `stations`,
  `hourly` (jsonb) - 1 ligne, 4 stations, 5 clés dans `hourly` (4 stations + `_params`).
* `raw.wu_<station>_<DDMMYY>` : `Time`, `Temperature`, `Dew_Point`, `Humidity`, `Wind`,
  `Speed`, `Gust`, `Pressure`, `Precip__Rate_`, `Precip__Accum_`, `UV`, `Solar`.
  **La destination remplace chaque caractère non alphanumérique par `_`**
  (`"Precip. Rate."` → `Precip__Rate_`) : constaté lors du test, staging DBT adapté.

Préparation Google : les `.xlsx` téléversés dans Drive restent des fichiers Excel
(URL avec `rtpof=true`, export Google Sheets refusé) ; il faut **Fichier → Enregistrer
au format Google Sheets** (nouvel identifiant de 44 caractères). Les valeurs sont
identiques ; seule l'heure est affichée `12:04 AM` au lieu de `00:04:00` - le cast
PostgreSQL `::time` gère les deux formats (vérifié : `12:04 PM` → 12:04).

Comptages par onglet identiques au fichier Excel (Ichtegem : 288, 285, 284, 288, 288,
288, 178) ; la ligne vide sous l'en-tête n'est pas émise par le connecteur.

## Incidents rencontrés et solutions

| # | Incident | Cause | Solution |
|---|---|---|---|
| 1 | 1re synchro : *Checking destination connection failed* | `host.docker.internal` non résolu dans kind (Linux) | passerelle du réseau `kind` (`AIRBYTE_DB_HOST`) |
| 2 | Onglets Excel fusionnés, date perdue | limitation du connecteur File | connecteur Google Sheets (1 flux par onglet) |
| 3 | Noms de colonnes différents de l'Excel | assainissement par la destination Postgres | staging DBT aligné sur les noms réels |
| 4b | Google Sheets : 403 *The caller does not have permission* | classeurs convertis = nouveaux fichiers, non partagés avec le compte de service | partage en lecture avec `account@greenlab-516609.iam.gserviceaccount.com` |
| 4 | **2e synchro en échec** : *cannot drop table infoclimat because other objects depend on it* | en Overwrite, Airbyte fait `DROP TABLE` + `RENAME` ; les **vues** DBT de staging dépendaient de la table RAW | couche staging matérialisée en **tables** : plus aucun objet DBT ne dépend directement de `raw` (option « Drop tables with CASCADE » écartée : elle supprimerait les objets DBT à chaque synchro) |

Validation : synchro → `dbt build` → synchro → `dbt build` : tout passe (PASS=102).
