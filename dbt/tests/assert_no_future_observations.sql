-- Règle métier : aucun relevé ne peut être daté dans le futur
-- (symptôme classique d'une mauvaise conversion de fuseau horaire).
select station_id, observed_at_utc, loaded_at
from {{ ref('fct_weather_observations') }}
where observed_at_utc > loaded_at + interval '5 minutes'
