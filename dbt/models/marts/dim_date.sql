-- Dimension calendrier (1 ligne par jour), utile aux agrégations temporelles
-- et aux variables calendaires des modèles de prévision (week-end, saison...).

with spine as (

    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('" ~ var('dim_date_start') ~ "' as date)",
        end_date="cast('" ~ var('dim_date_end') ~ "' as date) + interval '1 day'"
    ) }}

)

select
    to_char(date_day, 'YYYYMMDD')::int                          as date_key,
    date_day::date                                              as full_date,
    extract(year from date_day)::smallint                       as year,
    extract(quarter from date_day)::smallint                    as quarter,
    extract(month from date_day)::smallint                      as month,
    trim(to_char(date_day, 'TMMonth'))                          as month_name,
    extract(day from date_day)::smallint                        as day_of_month,
    extract(isodow from date_day)::smallint                     as day_of_week_iso,
    trim(to_char(date_day, 'TMDay'))                            as day_name,
    extract(week from date_day)::smallint                       as iso_week,
    extract(doy from date_day)::smallint                        as day_of_year,
    (extract(isodow from date_day) in (6, 7))                   as is_weekend,
    case
        when extract(month from date_day) in (12, 1, 2) then 'Hiver'
        when extract(month from date_day) in (3, 4, 5)  then 'Printemps'
        when extract(month from date_day) in (6, 7, 8)  then 'Été'
        else 'Automne'
    end                                                         as meteorological_season
from spine
