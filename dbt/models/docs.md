{% docs __overview__ %}
# GreenLab - Forecast 2.0 : pipeline ELT météo

Données météorologiques de stations complémentaires (réseau **InfoClimat** et stations
amateurs **Weather Underground**) mises à disposition des Data Scientists pour les
modèles de prévision de la demande d'électricité.

**Flux** : sources (JSON / Excel sur HTTPS) → **Airbyte** → PostgreSQL `raw` →
**DBT** (`staging` → `intermediate` → `marts`) → Data Science (SageMaker).

| Couche | Schéma | Matérialisation | Rôle |
|---|---|---|---|
| RAW | `raw` | tables Airbyte | données brutes, jamais modifiées |
| Staging | `staging` | vues | typage, unités métriques, nettoyage, 1 modèle par source |
| Intermediate | `intermediate` | vues | unification des sources, UTC, référentiels |
| Marts | `marts` | tables | schéma en étoile : `fct_weather_observations`, `dim_weather_stations`, `dim_date` |

Les Data Scientists se connectent avec le rôle `ds_reader` (lecture seule sur `marts`).
{% enddocs %}

{% docs dim_weather_stations %}
Dimension des stations météo : 4 stations InfoClimat (dont Lille-Lesquin, station
synop Météo-France) et 2 stations amateurs Weather Underground (La Madeleine - ILAMAD25,
Ichtegem - IICHTE19) dont les métadonnées (matériel, logiciel, altitude...) ont été
fournies par l'équipe projet.

Grain : 1 ligne par station. Clé primaire : `station_id`.
{% enddocs %}

{% docs fct_weather_observations %}
Table de faits des relevés météorologiques, toutes sources confondues.

* **Grain** : 1 ligne par station et par horodatage UTC (contrainte d'unicité).
* **Fréquences** : 5 min (Weather Underground), 10 min (InfoClimat static), 1 h (synop).
* **Unités** : métriques (°C, %, hPa, km/h, degrés, mm, W/m²).
* **Temps** : `observed_at_utc` sert de référence ; `observed_at_local` et `date_key`
  (date locale) servent aux analyses de consommation (heure légale).
* Les mesures absentes d'une source sont à NULL (ex. rayonnement solaire uniquement
  chez Weather Underground, visibilité et nébulosité uniquement en synop).
{% enddocs %}
