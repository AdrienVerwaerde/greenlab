-- Table de faits : 1 ligne par relevé (station x horodatage UTC).
-- Clés étrangères : station_id -> dim_weather_stations, date_key -> dim_date
-- (date locale de la station : pertinente pour la demande électrique).

select
    {{ dbt_utils.generate_surrogate_key(['station_id', 'observed_at_utc']) }}  as observation_id,
    station_id,
    to_char(observation_date_local, 'YYYYMMDD')::int                            as date_key,
    source_network,
    observed_at_utc,
    observed_at_local,
    temperature_c,
    dew_point_c,
    humidity_pct,
    pressure_hpa,
    wind_speed_kmh,
    wind_gust_kmh,
    wind_direction_deg,
    wind_direction_cardinal,
    precip_1h_mm,
    precip_3h_mm,
    precip_rate_mm_h,
    precip_accum_mm,
    visibility_m,
    snow_depth_cm,
    cloud_cover_octas,
    present_weather_code,
    uv_index,
    solar_radiation_wm2,
    loaded_at
from {{ ref('int_weather_observations__unioned') }}
