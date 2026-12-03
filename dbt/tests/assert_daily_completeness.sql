-- Règle métier : complétude journalière.
-- Pour chaque station et chaque journée locale complète (hors 1er et dernier jour,
-- partiels par construction), on attend au moins 95 % des relevés prévus d'après le
-- pas de mesure nominal de la station. En dessous, les Data Scientists doivent être
-- prévenus (capteur défaillant ou synchronisation incomplète).
{{ config(severity='warn') }}

with daily as (

    select
        f.station_id,
        f.date_key,
        count(*) as observation_count
    from {{ ref('fct_weather_observations') }} as f
    group by 1, 2

),

bounds as (

    select station_id, min(date_key) as first_day, max(date_key) as last_day
    from daily
    group by 1

)

select
    d.station_id,
    d.date_key,
    d.observation_count,
    (1440 / s.nominal_interval_minutes)                                   as expected_count,
    round(100.0 * d.observation_count / (1440 / s.nominal_interval_minutes), 1) as completeness_pct
from daily as d
inner join bounds as b using (station_id)
inner join {{ ref('dim_weather_stations') }} as s using (station_id)
where d.date_key > b.first_day
  and d.date_key < b.last_day
  and d.observation_count < 0.95 * (1440 / s.nominal_interval_minutes)
