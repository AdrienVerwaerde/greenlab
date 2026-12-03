-- Référentiel de normalisation des directions de vent (libellé brut -> code + degrés).

select
    raw_label,
    cardinal                    as wind_direction_cardinal,
    degrees::numeric(5, 1)      as wind_direction_deg
from {{ ref('wind_direction_cardinals') }}
