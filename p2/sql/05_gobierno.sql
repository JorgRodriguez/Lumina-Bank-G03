SELECT table_schema,table_name,column_name,data_type
FROM `lumina_p2_oro.INFORMATION_SCHEMA.COLUMNS`
WHERE table_name IN ('fact_operaciones_dia','dim_distrito','contexto_dia_distrito','fact_paysim_dia')
ORDER BY table_name,ordinal_position;

SELECT COUNTIF(REGEXP_CONTAINS(LOWER(column_name),r'account|token|customer|event_id')) AS campos_sensibles_en_oro
FROM `lumina_p2_oro.INFORMATION_SCHEMA.COLUMNS`;

SELECT schema_name,location,creation_time FROM `region-us`.INFORMATION_SCHEMA.SCHEMATA
WHERE schema_name IN ('lumina_p2_plata','lumina_p2_oro','lumina_p2_stream') ORDER BY schema_name;
