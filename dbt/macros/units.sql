{#
    Standardisation des formats : les relevés Weather Underground arrivent en texte
    avec unité impériale ("53.4 °F", "3.2 mph", "30.01 in", "0 w/m²").
    On extrait la partie numérique puis on convertit en système métrique, aligné sur
    InfoClimat (°C, km/h, hPa, mm).
#}

{% macro parse_numeric(column) -%}
    nullif(regexp_replace(trim(cast({{ column }} as text)), '[^0-9.\-]', '', 'g'), '')::numeric
{%- endmacro %}

{% macro fahrenheit_to_celsius(expr) -%}
    round((({{ expr }}) - 32) * 5.0 / 9.0, 1)
{%- endmacro %}

{% macro mph_to_kmh(expr) -%}
    round(({{ expr }}) * 1.609344, 1)
{%- endmacro %}

{% macro inhg_to_hpa(expr) -%}
    round(({{ expr }}) * 33.8638866667, 1)
{%- endmacro %}

{% macro inch_to_mm(expr) -%}
    round(({{ expr }}) * 25.4, 2)
{%- endmacro %}

{#- Valeur texte vide -> NULL, puis cast -#}
{% macro json_numeric(json_expr) -%}
    nullif(trim({{ json_expr }}), '')::numeric
{%- endmacro %}
