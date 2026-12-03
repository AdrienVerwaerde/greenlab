{#
    Test générique métier : continuité des séries temporelles.
    Échoue pour chaque paire de relevés consécutifs (par station) séparés de plus de
    `max_gap_minutes`. Un trou signale un capteur en panne ou un flux d'ingestion incomplet.
#}
{% test no_observation_gap(model, column_name, partition_by, max_gap_minutes) %}

with ordered as (

    select
        {{ partition_by }} as partition_value,
        {{ column_name }}  as observed_at,
        lag({{ column_name }}) over (
            partition by {{ partition_by }}
            order by {{ column_name }}
        ) as previous_observed_at
    from {{ model }}

)

select
    partition_value,
    previous_observed_at,
    observed_at,
    extract(epoch from observed_at - previous_observed_at) / 60 as gap_minutes
from ordered
where previous_observed_at is not null
  and observed_at - previous_observed_at > interval '{{ max_gap_minutes }} minutes'

{% endtest %}
