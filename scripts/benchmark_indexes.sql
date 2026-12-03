-- Étape 3 - Vérification des performances des index.
--
-- Avec ~5 000 lignes, PostgreSQL lit toute la table quel que soit l'index (plus rapide).
-- Pour mesurer l'intérêt des index choisis, on simule une volumétrie de production :
-- 20 stations x 1 an au pas de 10 min (~1 M lignes) dans un schéma jetable `bench`,
-- avec la même structure et les mêmes index que marts.fct_weather_observations.
-- Requêtes testées = usages typiques des Data Scientists.
--
-- Exécution :  docker compose exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < scripts/benchmark_indexes.sql

\timing off
drop schema if exists bench cascade;
create schema bench;

create table bench.fct as
select
    md5(s::text || ts::text)                      as observation_id,
    'ST' || lpad(s::text, 3, '0')                 as station_id,
    to_char(ts, 'YYYYMMDD')::int                  as date_key,
    ts                                            as observed_at_utc,
    10 + 8 * sin(extract(doy from ts) / 58.0) + random() * 3 as temperature_c,
    70 + random() * 30                            as humidity_pct
from generate_series(1, 20) as s,
     generate_series('2025-01-01'::timestamptz, '2025-12-31 23:50'::timestamptz, interval '10 minutes') as ts
order by ts, s;  -- ordre d'insertion chronologique, comme une ingestion quotidienne

alter table bench.fct add primary key (observation_id);
analyze bench.fct;
select count(*) as rows_simulated, pg_size_pretty(pg_total_relation_size('bench.fct')) as size_without_indexes from bench.fct;

\echo '=== SANS index (hors PK) ==='
\echo '--- Q1 : 1 station, 1 semaine'
explain (analyze, costs off, timing on, summary on)
select observed_at_utc, temperature_c from bench.fct
where station_id = 'ST007' and observed_at_utc >= '2025-03-01' and observed_at_utc < '2025-03-08';

\echo '--- Q2 : moyenne journalière toutes stations sur 1 mois (filtre date_key)'
explain (analyze, costs off, timing on, summary on)
select date_key, station_id, avg(temperature_c) from bench.fct
where date_key between 20250601 and 20250630 group by 1, 2;

\echo '--- Q3 : toutes stations, 1 journée (filtre horodatage)'
explain (analyze, costs off, timing on, summary on)
select station_id, max(temperature_c) from bench.fct
where observed_at_utc >= '2025-10-05' and observed_at_utc < '2025-10-06' group by 1;

-- Index retenus pour marts.fct_weather_observations
create unique index on bench.fct (station_id, observed_at_utc);
create index on bench.fct using brin (date_key);
create index on bench.fct using brin (observed_at_utc);
analyze bench.fct;

\echo '=== AVEC index ==='
\echo '--- Q1 : 1 station, 1 semaine'
explain (analyze, costs off, timing on, summary on)
select observed_at_utc, temperature_c from bench.fct
where station_id = 'ST007' and observed_at_utc >= '2025-03-01' and observed_at_utc < '2025-03-08';

\echo '--- Q2 : moyenne journalière toutes stations sur 1 mois (filtre date_key)'
explain (analyze, costs off, timing on, summary on)
select date_key, station_id, avg(temperature_c) from bench.fct
where date_key between 20250601 and 20250630 group by 1, 2;

\echo '--- Q3 : toutes stations, 1 journée (filtre horodatage)'
explain (analyze, costs off, timing on, summary on)
select station_id, max(temperature_c) from bench.fct
where observed_at_utc >= '2025-10-05' and observed_at_utc < '2025-10-06' group by 1;

select indexrelid::regclass as index_name, pg_size_pretty(pg_relation_size(indexrelid)) as size
from pg_index where indrelid = 'bench.fct'::regclass;

drop schema bench cascade;
