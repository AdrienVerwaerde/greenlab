-- Règle métier : cohérence entre stations voisines.
-- La Madeleine (station amateur, ILAMAD25) est à ~10 km de Lille-Lesquin (synop
-- Météo-France, 07015). Sur un même créneau horaire UTC, l'écart moyen de température
-- doit rester faible. Ce test valide à la fois la qualité du capteur amateur, la
-- conversion °F -> °C et la conversion heure locale -> UTC (un décalage de fuseau
-- d'1 ou 2 h fait exploser l'écart).
{{ config(severity='error') }}

with hourly as (

    select
        station_id,
        date_trunc('hour', observed_at_utc) as hour_utc,
        avg(temperature_c)                  as temperature_c
    from {{ ref('fct_weather_observations') }}
    where station_id in ('ILAMAD25', '07015')
    group by 1, 2

),

paired as (

    select
        a.hour_utc,
        a.temperature_c - r.temperature_c as delta_c
    from hourly as a
    inner join hourly as r
        on a.hour_utc = r.hour_utc
    where a.station_id = 'ILAMAD25'
      and r.station_id = '07015'

)

select
    count(*)                     as paired_hours,
    round(avg(abs(delta_c)), 2)  as mean_abs_delta_c,
    round(max(abs(delta_c)), 2)  as max_abs_delta_c
from paired
having count(*) = 0                -- aucune heure commune : problème d'alignement
    or avg(abs(delta_c)) > 1.5     -- écart moyen anormal
    or max(abs(delta_c)) > 5       -- écart ponctuel aberrant
