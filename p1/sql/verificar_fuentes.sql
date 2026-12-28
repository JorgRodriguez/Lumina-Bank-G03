-- Ejecutar por separado. Presupuestar o hacer dry run antes de escanear tablas de hechos.
-- Metadata: existencia, ubicación del job US y tablas listadas. El prefijo de proyecto es exacto.
SELECT table_name,creation_time,table_type
FROM `bigquery-public-data.sec_quarterly_financials.INFORMATION_SCHEMA.TABLES`
ORDER BY creation_time DESC;

-- Metadata de esquema SEC. Construir luego una prueba de fecha efectiva según la columna identificada.
SELECT table_name,column_name,data_type
FROM `bigquery-public-data.sec_quarterly_financials.INFORMATION_SCHEMA.COLUMNS`
WHERE table_name='quick_summary';

SELECT table_name, column_name,data_type
FROM `bigquery-public-data.google_trends.INFORMATION_SCHEMA.COLUMNS`
WHERE table_name IN ('top_terms','international_top_terms');

-- Ejemplo sin supuesta equivalencia con DataLandia.
SELECT country_code,region_name,refresh_date,term
FROM `bigquery-public-data.google_trends.international_top_terms`
WHERE refresh_date=DATE_SUB(CURRENT_DATE(),INTERVAL 1 DAY) AND country_code='CA'
LIMIT 25;
