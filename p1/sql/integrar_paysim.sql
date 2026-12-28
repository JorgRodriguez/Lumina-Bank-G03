-- PaySim es una fuente pública sintética. Distrito y fechas son de laboratorio.
-- La etiqueta de fraude permite describir la muestra retrospectivamente.
ASSERT (
  SELECT COUNT(*) > 0 AND COUNT(*) = COUNT(DISTINCT event_id)
  FROM `lumina_bronze.paysim_sample`
) AS 'Muestra vacía o identificador PaySim repetido';

ASSERT (
  SELECT COUNT(*) = COUNT(DISTINCT district_id) FROM `lumina_bronze.districts`
) AS 'Catálogo de distritos duplicado';

ASSERT (
  SELECT COUNT(*) = COUNT(DISTINCT TO_JSON_STRING(STRUCT(business_date, district_id)))
  FROM `lumina_bronze.context_daily`
) AS 'Contexto duplicado por fecha y distrito';

CREATE TEMP TABLE base AS
SELECT
  s.*,
  DATE_FROM_UNIX_DATE(UNIX_DATE(DATE '2026-12-14') + DIV(step_hour - 1, 24)) AS business_date,
  FORMAT('D%02d', MOD(source_row - 1, 8) + 1) AS district_id
FROM `lumina_bronze.paysim_sample` AS s;

CREATE TEMP TABLE resultado AS
SELECT
  b.*,
  d.region_code,
  c.holiday_flag,
  c.daily_context_index
FROM base AS b
LEFT JOIN `lumina_bronze.districts` AS d USING (district_id)
LEFT JOIN `lumina_bronze.context_daily` AS c USING (business_date, district_id);

ASSERT (
  (SELECT COUNT(*) FROM base) = (SELECT COUNT(*) FROM resultado)
  AND (SELECT SUM(amount_simulated) FROM base) = (SELECT SUM(amount_simulated) FROM resultado)
  AND (SELECT COUNTIF(region_code IS NULL OR holiday_flag IS NULL OR daily_context_index IS NULL)
       FROM resultado) = 0
) AS 'El cruce cambió el total o faltó un distrito o contexto';

CREATE OR REPLACE TABLE `lumina_silver.paysim_enriched`
PARTITION BY business_date
AS SELECT * FROM resultado;

CREATE OR REPLACE TABLE `lumina_gold.paysim_daily`
PARTITION BY business_date AS
SELECT
  business_date,
  district_id,
  operation,
  COUNT(*) AS operaciones,
  SUM(amount_simulated) AS monto_unidades_simuladas,
  COUNTIF(fraud_label = 1) AS casos_etiquetados_offline
FROM resultado
GROUP BY business_date, district_id, operation;

SELECT
  (SELECT COUNT(*) FROM base) AS filas_antes,
  (SELECT COUNT(*) FROM resultado) AS filas_despues,
  (SELECT COUNTIF(region_code IS NULL OR holiday_flag IS NULL OR daily_context_index IS NULL)
   FROM resultado) AS filas_sin_contexto,
  (SELECT SUM(amount_simulated) FROM base) AS monto_antes_unidades_simuladas,
  (SELECT SUM(amount_simulated) FROM resultado) AS monto_despues_unidades_simuladas,
  (SELECT COUNTIF(fraud_label = 1) FROM resultado) AS etiquetas_positivas_observadas;
