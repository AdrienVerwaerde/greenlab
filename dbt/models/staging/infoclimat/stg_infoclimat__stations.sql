-- Une ligne par station InfoClimat, extraite du tableau JSON `stations`
-- du document le plus récent synchronisé par Airbyte.

with latest_document as (

    select stations, _airbyte_extracted_at
    from {{ source('infoclimat', 'infoclimat') }}
    order by _airbyte_extracted_at desc
    limit 1

),

stations as (

    select
        s.value ->> 'id'                                as station_id,
        s.value ->> 'name'                              as station_name,
        (s.value ->> 'latitude')::numeric(8, 5)         as latitude,
        (s.value ->> 'longitude')::numeric(8, 5)        as longitude,
        (s.value ->> 'elevation')::numeric(7, 1)        as elevation_m,
        s.value ->> 'type'                              as station_type,
        s.value -> 'license' ->> 'license'              as license,
        s.value -> 'license' ->> 'url'                  as license_url,
        s.value -> 'license' ->> 'source'               as data_provider,
        s.value -> 'license' ->> 'metadonnees'          as metadata_url,
        d._airbyte_extracted_at                         as loaded_at
    from latest_document as d
    cross join lateral jsonb_array_elements(d.stations) as s(value)

)

select * from stations
