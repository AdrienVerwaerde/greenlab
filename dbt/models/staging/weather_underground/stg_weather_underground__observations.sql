-- Une ligne par relevé Weather Underground (station x horodatage local).
--
-- Les tables RAW `<station>_<DDMMYY>` (1 par onglet / journée) sont empilées :
--   * la date vient du nom de la table (= nom de l'onglet), l'heure de la colonne "Time" ;
--   * les valeurs texte avec unité impériale sont converties en métrique ;
--   * la ligne vide qui suit l'en-tête dans chaque onglet est écartée.
-- La conversion heure locale -> UTC se fait en couche intermediate (fuseau de la station).
-- Noms de colonnes : la destination PostgreSQL d'Airbyte remplace chaque caractère
-- non alphanumérique par "_" ("Dew Point" -> "Dew_Point", "Precip. Rate." -> "Precip__Rate_").

{%- set stations = var('weather_underground_stations') %}
{%- set days = var('weather_underground_sheet_days') %}

with unioned as (

    {% for station_id, prefix in stations.items() %}
    {%- for day in days %}
    select
        '{{ station_id }}'::varchar(20)                      as station_id,
        '{{ prefix }}_{{ day }}'                             as source_table,
        to_date('{{ day }}', 'DDMMYY')                       as observation_date_local,
        cast("Time" as text)                                 as time_raw,
        "Temperature"                                        as temperature_raw,
        "Dew_Point"                                          as dew_point_raw,
        "Humidity"                                           as humidity_raw,
        "Wind"                                               as wind_raw,
        "Speed"                                              as speed_raw,
        "Gust"                                               as gust_raw,
        "Pressure"                                           as pressure_raw,
        "Precip__Rate_"                                      as precip_rate_raw,
        "Precip__Accum_"                                     as precip_accum_raw,
        cast("UV" as text)                                   as uv_raw,
        "Solar"                                              as solar_raw,
        _airbyte_extracted_at                                as loaded_at
    from {{ source('weather_underground', prefix ~ '_' ~ day) }}
    {% if not loop.last %}union all{% endif %}
    {%- endfor %}
    {% if not loop.last %}union all{% endif %}
    {%- endfor %}

),

typed as (

    select
        station_id,
        source_table,
        observation_date_local,
        (observation_date_local + time_raw::time)                               as observed_at_local,
        {{ fahrenheit_to_celsius(parse_numeric('temperature_raw')) }}           as temperature_c,
        {{ fahrenheit_to_celsius(parse_numeric('dew_point_raw')) }}             as dew_point_c,
        {{ parse_numeric('humidity_raw') }}                                     as humidity_pct,
        nullif(trim(wind_raw), '')                                              as wind_direction_label,
        {{ mph_to_kmh(parse_numeric('speed_raw')) }}                            as wind_speed_kmh,
        {{ mph_to_kmh(parse_numeric('gust_raw')) }}                             as wind_gust_kmh,
        {{ inhg_to_hpa(parse_numeric('pressure_raw')) }}                        as pressure_hpa,
        {{ inch_to_mm(parse_numeric('precip_rate_raw')) }}                      as precip_rate_mm_h,
        {{ inch_to_mm(parse_numeric('precip_accum_raw')) }}                     as precip_accum_mm,
        {{ parse_numeric('uv_raw') }}::smallint                                 as uv_index,
        {{ parse_numeric('solar_raw') }}                                        as solar_radiation_wm2,
        loaded_at
    from unioned
    where nullif(trim(time_raw), '') is not null

),

deduplicated as (

    select
        typed.*,
        row_number() over (
            partition by station_id, observed_at_local
            order by loaded_at desc
        ) as row_num
    from typed

)

select
    station_id,
    source_table,
    observation_date_local,
    observed_at_local,
    temperature_c,
    dew_point_c,
    humidity_pct,
    wind_direction_label,
    wind_speed_kmh,
    wind_gust_kmh,
    pressure_hpa,
    precip_rate_mm_h,
    precip_accum_mm,
    uv_index,
    solar_radiation_wm2,
    loaded_at
from deduplicated
where row_num = 1
