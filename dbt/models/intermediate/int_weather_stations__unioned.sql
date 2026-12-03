-- Référentiel unifié des stations (InfoClimat + Weather Underground), enrichi de
-- statistiques calculées sur les relevés (pas de mesure nominal, période couverte).

with infoclimat as (

    select
        station_id::varchar(20)                 as station_id,
        station_name,
        'InfoClimat'                            as network,
        station_type,
        latitude,
        longitude,
        elevation_m,
        station_name                            as city,
        null::text                              as state,
        'FR'                                    as country_code,
        '{{ var("infoclimat_timezone") }}'      as timezone,
        null::text                              as hardware,
        null::text                              as software,
        license,
        license_url,
        data_provider,
        metadata_url
    from {{ ref('stg_infoclimat__stations') }}

),

weather_underground as (

    select
        station_id,
        station_name,
        'Weather Underground'                   as network,
        'amateur'                               as station_type,
        latitude,
        longitude,
        elevation_m,
        city,
        state,
        country_code,
        timezone,
        hardware,
        software,
        null::text                              as license,
        null::text                              as license_url,
        'Weather Underground'                   as data_provider,
        'https://www.wunderground.com/dashboard/pws/' || station_id as metadata_url
    from {{ ref('stg_weather_underground__stations') }}

),

stations as (

    select * from infoclimat
    union all
    select * from weather_underground

),

-- Pas de mesure le plus fréquent (mode) entre deux relevés consécutifs
intervals as (

    select
        station_id,
        extract(epoch from observed_at_utc - lag(observed_at_utc) over (
            partition by station_id order by observed_at_utc
        )) / 60 as interval_minutes
    from {{ ref('int_weather_observations__unioned') }}

),

interval_stats as (

    select
        station_id,
        mode() within group (order by interval_minutes)::smallint as nominal_interval_minutes
    from intervals
    where interval_minutes is not null
    group by station_id

),

coverage as (

    select
        station_id,
        min(observed_at_utc)  as first_observation_at_utc,
        max(observed_at_utc)  as last_observation_at_utc,
        count(*)              as observation_count
    from {{ ref('int_weather_observations__unioned') }}
    group by station_id

)

select
    s.*,
    i.nominal_interval_minutes,
    c.first_observation_at_utc,
    c.last_observation_at_utc,
    coalesce(c.observation_count, 0) as observation_count
from stations as s
left join interval_stats as i using (station_id)
left join coverage as c using (station_id)
