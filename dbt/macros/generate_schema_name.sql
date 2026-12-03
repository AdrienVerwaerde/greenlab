{#
    Par défaut DBT préfixe les schémas personnalisés par le schéma cible
    ("staging_marts"). On veut des schémas lisibles et stables pour les
    Data Scientists : raw / staging / intermediate / marts.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
