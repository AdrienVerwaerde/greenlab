# Journal de bord - Forecast 2.0

## 03/12/2026

### Analyse du besoin et des sources
* Lecture du brief (mail d'Enzo) : pipeline ELT Airbyte → PostgreSQL → DBT, conservation
  de **toutes** les informations, schéma adapté à l'analytique, données utilisées depuis
  SageMaker.
* Profilage des 3 fichiers :
  * JSON InfoClimat : 1 document, `hourly` = `{station: [relevés]}` + clé technique
    `_params` ; 4 stations ; valeurs numériques **en texte** ; `nebulosite` parfois `""`.
    Station synop 07015 au pas horaire avec 4 variables en plus (visibilité,
    nébulosité, neige, temps présent).
  * Excel WU : **1 onglet par jour**, la date n'est que dans le nom de l'onglet ;
    unités impériales en texte (`"53.4 °F"`) ; ligne vide sous l'en-tête ; libellés de
    vent hétérogènes (`N` et `North`) ; pas de 5 min, quelques trous (max 27 min).
* **Décision** : 1 flux Airbyte par onglet (`dataset_name = <station>_<DDMMYY>`) pour
  conserver la date sans transformer la donnée avant ingestion.

### Étape 0 - Environnement
* PostgreSQL 16 + image DBT en Docker Compose, rôles à moindre privilège créés à l'init.
* Première image avec dbt-core 1.10 → DBT signale une version dépréciée ; passage à
  **dbt-core 1.12.8 / dbt-postgres 1.11.0** (dernières versions de DBT Core v1).
* **Airbyte** : Docker Compose n'est plus supporté depuis Airbyte 1.0 → installation
  avec `abctl` (voir « Étape 1 (suite) »).

### Étape 1 - Ingestion
* Configuration Airbyte rédigée (`airbyte/connectors/`) : source File (HTTPS), destination
  Postgres schéma `raw`, Full refresh / Overwrite, synchro horaire.
* Pour avancer sur DBT sans attendre Airbyte : script `scripts/load_raw_dev.py` qui
  télécharge les mêmes fichiers et crée les tables RAW **au format de la destination
  Airbyte** (valeurs brutes + colonnes `_airbyte_*`). Volumétries vérifiées.
* Vérification du fuseau des stations WU : corrélation La Madeleine / Lille-Lesquin
  maximale (0,991) avec un décalage de +2 h → heure locale CEST.

### Étape 2 - DBT
* Couches staging (vues) / intermediate (vues) / marts (tables) ; sources déclarées.
* Seeds : métadonnées des stations amateurs (fournies par le projet) + référentiel des
  directions de vent.
* Premier build : 4 950 relevés, 6 stations ; contrôle croisé avec RAW OK.
* Découverte : le cumul de pluie de La Madeleine repart à 0 à **08:00** locale →
  documenté dans la colonne.

### Étape 3 - Optimisation / sécurisation
* Contrats DBT `enforced` : PK, FK, UNIQUE sur le grain, NOT NULL, CHECK physiques.
* Problème : 2e `dbt build` en échec « relation uq_… already exists ». Cause : nom de
  contrainte fixe ; DBT construit d'abord `table__dbt_tmp` avant de renommer, et les noms
  d'index sont uniques par schéma. **Solution** : laisser PostgreSQL nommer la contrainte.
  Leçon : toujours lancer le build deux fois (idempotence).
* Avertissement DBT « numeric sans précision » → précisions explicites.
* Benchmark sur 1 M de lignes simulées : index composite ×13 sur requête station+semaine,
  BRIN horodatage ×7 sur requête journée. B-tree `date_key` peu utile (7,2 Mo pour un
  gain faible) → remplacé par un **BRIN** (24 ko, performances équivalentes).

### Étape 4 - Qualité et documentation
* 90 tests : standards (unique, not_null, relationships, accepted_values), plages
  physiques, 3 règles d'expression, 1 test générique maison (trous de série), 3 tests
  singuliers (cohérence entre stations voisines, complétude, pas de relevé futur).
* Test en échec au premier passage : plage des degrés du référentiel (`inclusive: false`
  excluait 0° = Nord) → erreur dans la définition du test, corrigée.
* Résultat final : **PASS=102, WARN=0, ERROR=0** ; fraîcheur 15/15.
* Documentation DBT générée et servie (http://localhost:8081), lineage vérifié.

### Étape 1 (suite) - Airbyte réel
* Installation : l'installeur officiel exige `sudo` (copie dans /usr/local/bin) ;
  binaire de la release GitHub v0.30.4 copié dans `~/.local/bin` (checksum SHA-256
  vérifié). `abctl local install` → **Airbyte 2.6.0** en ~7 min, UI sur :8000.
* Configuration par l'API publique (`airbyte/setup_airbyte.py`), une source d'abord.
* **Incident 1** - 1re synchro InfoClimat en échec (*HikariPool - Connection is not
  available*) : `host.docker.internal` n'existe pas dans le cluster kind sous Linux.
  Solution : passerelle du réseau Docker `kind` (172.19.0.1), calculée par
  `scripts/airbyte_env.sh`. → synchro OK, table `raw.infoclimat` **identique au contrat**
  utilisé pour développer DBT.
* **Incident 2** - test d'un onglet Excel avec le connecteur File et
  `reader_options.sheet_name` : 1 899 lignes = les 7 jours mélangés. Lecture du code
  du connecteur (v0.6.1) : tous les onglets sont concaténés, le nom d'onglet est perdu,
  `sheet_name` ignoré. L'ordre des lignes n'est pas conservé non plus (tri sur
  `_airbyte_raw_id`) → la date est irrécupérable. **Décision** (validée avec l'équipe) :
  connecteur **Google Sheets** (1 flux par onglet, préfixe `wu_<station>_`).
* **Incident 3** - noms de colonnes assainis par la destination (`Dew Point` →
  `Dew_Point`, `Precip. Rate.` → `Precip__Rate_`) : staging DBT et script de secours alignés.
* **Incident 4** - 2e synchro InfoClimat en échec : *cannot drop table infoclimat because
  other objects depend on it*. En Overwrite, Airbyte fait `DROP TABLE` + `RENAME` ; les
  vues de staging en dépendaient. Solution : staging matérialisé en **tables**.
  Validation : synchro → dbt build → synchro → dbt build, tout est vert.

### Étape 1 (fin) - Sources Google Sheets
* Classeurs convertis en Google Sheets (les `.xlsx` téléversés n'étaient pas lisibles
  par l'API : fichiers Office ouverts dans l'éditeur), compte de service Google créé,
  classeurs partagés en lecture (1er essai : 403, partage manquant sur les copies converties).
* Tables `raw.wu_*` du script de secours supprimées, puis synchro **Ichtegem seule** :
  7 tables, comptages par onglet identiques à l'Excel, heures `12:04 AM` correctement
  converties. Puis La Madeleine.
* Synchro complète des 3 connexions → `dbt build` : **PASS=102**, fraîcheur 15/15,
  4 950 relevés (identique au chargement de développement : le contrat RAW était juste).

### Reste à faire
* Captures d'écran Airbyte / DBT / lineage pour la soutenance (étape 6).
