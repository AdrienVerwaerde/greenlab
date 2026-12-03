-- Dimension des stations météo (InfoClimat + stations amateurs Weather Underground).

select
    station_id,
    station_name,
    network,
    station_type,
    latitude,
    longitude,
    elevation_m,
    city,
    state,
    country_code,
    timezone,
    hardware,
    software,
    license,
    license_url,
    data_provider,
    metadata_url,
    nominal_interval_minutes,
    first_observation_at_utc,
    last_observation_at_utc,
    observation_count
from {{ ref('int_weather_stations__unioned') }}
