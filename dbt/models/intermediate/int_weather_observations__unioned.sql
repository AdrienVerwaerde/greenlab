-- Relevés unifiés InfoClimat + Weather Underground sur un format commun :
--   * horodatage UTC + heure locale de la station ;
--   * unités métriques ;
--   * direction du vent en degrés ET en code cardinal (16 points) pour toutes les sources ;
--   * colonnes propres à une source conservées (NULL pour l'autre) : aucune perte d'information.

with wu_stations as (

    select station_id, timezone
    from {{ ref('stg_weather_underground__stations') }}

),

wind_directions as (

    select * from {{ ref('stg_weather_underground__wind_directions') }}

),

weather_underground as (

    select
        o.station_id,
        'Weather Underground'                               as source_network,
        (o.observed_at_local at time zone s.timezone)       as observed_at_utc,
        o.observed_at_local,
        o.observation_date_local,
        o.temperature_c,
        o.dew_point_c,
        o.humidity_pct,
        o.pressure_hpa,
        o.wind_speed_kmh,
        o.wind_gust_kmh,
        w.wind_direction_deg,
        w.wind_direction_cardinal,
        null::numeric                                       as precip_1h_mm,
        null::numeric                                       as precip_3h_mm,
        o.precip_rate_mm_h,
        o.precip_accum_mm,
        null::numeric                                       as visibility_m,
        null::numeric                                       as snow_depth_cm,
        null::smallint                                      as cloud_cover_octas,
        null::text                                          as present_weather_code,
        o.uv_index,
        o.solar_radiation_wm2,
        o.loaded_at
    from {{ ref('stg_weather_underground__observations') }} as o
    inner join wu_stations as s
        on o.station_id = s.station_id
    left join wind_directions as w
        on o.wind_direction_label = w.raw_label

),

infoclimat as (

    select
        station_id::varchar(20)                             as station_id,
        'InfoClimat'                                        as source_network,
        observed_at_utc,
        (observed_at_utc at time zone '{{ var("infoclimat_timezone") }}')         as observed_at_local,
        (observed_at_utc at time zone '{{ var("infoclimat_timezone") }}')::date   as observation_date_local,
        temperature_c,
        dew_point_c,
        humidity_pct,
        pressure_hpa,
        wind_speed_kmh,
        wind_gust_kmh,
        wind_direction_deg,
        case
            when wind_direction_deg is not null then
                (array['N','NNE','NE','ENE','E','ESE','SE','SSE',
                       'S','SSW','SW','WSW','W','WNW','NW','NNW'])
                [((round(wind_direction_deg / 22.5)::int % 16) + 1)]
        end                                                 as wind_direction_cardinal,
        precip_1h_mm,
        precip_3h_mm,
        null::numeric                                       as precip_rate_mm_h,
        null::numeric                                       as precip_accum_mm,
        visibility_m,
        snow_depth_cm,
        cloud_cover_octas,
        present_weather_code,
        null::smallint                                      as uv_index,
        null::numeric                                       as solar_radiation_wm2,
        loaded_at
    from {{ ref('stg_infoclimat__observations') }}

)

select * from infoclimat
union all
select * from weather_underground
