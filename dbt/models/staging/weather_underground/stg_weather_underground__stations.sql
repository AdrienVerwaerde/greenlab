-- Métadonnées des stations amateurs (fournies par l'équipe projet, chargées en seed).

select
    station_id::varchar(20)          as station_id,
    station_name,
    latitude::numeric(8, 5)          as latitude,
    longitude::numeric(8, 5)         as longitude,
    elevation_m::numeric(7, 1)       as elevation_m,
    city,
    nullif(trim(state), '')          as state,
    country_code,
    hardware,
    software,
    timezone
from {{ ref('weather_underground_stations') }}
