-- Une ligne par relevé InfoClimat (station x horodatage UTC).
-- Le JSON `hourly` est aplati : {station_id: [relevé, ...], _params: [...]}.
-- Les valeurs arrivent en texte ("7.6", "" ou null) : cast numérique, "" -> NULL.
-- Unités déjà métriques (cf. metadata) : °C, hPa, %, km/h, degrés, mm, m, cm, octas.

with documents as (

    select hourly, _airbyte_extracted_at
    from {{ source('infoclimat', 'infoclimat') }}

),

flattened as (

    select
        st.key                       as station_id_key,
        r.value                      as rec,
        d._airbyte_extracted_at      as loaded_at
    from documents as d
    cross join lateral jsonb_each(d.hourly) as st(key, value)
    cross join lateral jsonb_array_elements(st.value) as r(value)
    where st.key <> '_params'
      and jsonb_typeof(st.value) = 'array'

),

typed as (

    select
        coalesce(rec ->> 'id_station', station_id_key)              as station_id,
        ((rec ->> 'dh_utc')::timestamp at time zone 'UTC')          as observed_at_utc,
        {{ json_numeric("rec ->> 'temperature'") }}                 as temperature_c,
        {{ json_numeric("rec ->> 'point_de_rosee'") }}              as dew_point_c,
        {{ json_numeric("rec ->> 'humidite'") }}                    as humidity_pct,
        {{ json_numeric("rec ->> 'pression'") }}                    as pressure_hpa,
        {{ json_numeric("rec ->> 'vent_moyen'") }}                  as wind_speed_kmh,
        {{ json_numeric("rec ->> 'vent_rafales'") }}                as wind_gust_kmh,
        {{ json_numeric("rec ->> 'vent_direction'") }}              as wind_direction_deg,
        {{ json_numeric("rec ->> 'pluie_1h'") }}                    as precip_1h_mm,
        {{ json_numeric("rec ->> 'pluie_3h'") }}                    as precip_3h_mm,
        {{ json_numeric("rec ->> 'visibilite'") }}                  as visibility_m,
        {{ json_numeric("rec ->> 'neige_au_sol'") }}                as snow_depth_cm,
        {{ json_numeric("rec ->> 'nebulosite'") }}::smallint        as cloud_cover_octas,
        nullif(trim(rec ->> 'temps_omm'), '')                       as present_weather_code,
        loaded_at
    from flattened

),

-- Si Airbyte est en mode "append", un même relevé peut apparaître dans plusieurs
-- synchronisations : on garde la version la plus récente.
deduplicated as (

    select
        typed.*,
        row_number() over (
            partition by station_id, observed_at_utc
            order by loaded_at desc
        ) as row_num
    from typed

)

select
    station_id,
    observed_at_utc,
    temperature_c,
    dew_point_c,
    humidity_pct,
    pressure_hpa,
    wind_speed_kmh,
    wind_gust_kmh,
    wind_direction_deg,
    precip_1h_mm,
    precip_3h_mm,
    visibility_m,
    snow_depth_cm,
    cloud_cover_octas,
    present_weather_code,
    loaded_at
from deduplicated
where row_num = 1
