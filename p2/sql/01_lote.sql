ASSERT @desde <= @hasta AND DATE_DIFF(@hasta,@desde,DAY) < 31 AS 'Rango invalido (maximo 31 dias)';

CREATE TEMP TABLE distritos AS
SELECT district_id, region_code FROM `lumina_bronze.districts`;
ASSERT (SELECT COUNT(*)>0 AND COUNT(*)=COUNT(DISTINCT district_id)
  AND COUNTIF(region_code IS NULL)=0 FROM distritos) AS 'Revisar el catalogo de distritos';

CREATE TEMP TABLE contexto AS
SELECT business_date,district_id,holiday_flag,daily_context_index
FROM `lumina_bronze.context_daily` WHERE business_date BETWEEN @desde AND @hasta;
ASSERT (SELECT COUNT(*)=COUNT(DISTINCT TO_JSON_STRING(STRUCT(business_date,district_id)))
  AND COUNTIF(district_id IS NULL OR holiday_flag IS NULL OR daily_context_index IS NULL)=0
  FROM contexto) AS 'Contexto duplicado o incompleto';

CREATE TEMP TABLE cierres AS
SELECT business_date,entity_id,currency,n,amount_cents
FROM `lumina_bronze.closures` WHERE business_date BETWEEN @desde AND @hasta;
ASSERT (SELECT COUNT(*)>0 AND COUNT(*)=COUNT(DISTINCT TO_JSON_STRING(STRUCT(business_date,entity_id,currency)))
  AND COUNTIF(entity_id IS NULL OR currency IS NULL OR n IS NULL OR amount_cents IS NULL)=0
  FROM cierres) AS 'Cierres vacios, duplicados o incompletos';

CREATE TEMP TABLE entrada AS
SELECT e.*, DATE(event_time,'UTC') AS business_date,
  CASE WHEN COALESCE(schema_version,0)<>1 THEN 'schema_version'
       WHEN COALESCE(amount_cents,0)<=0 THEN 'amount_cents'
       WHEN d.district_id IS NULL THEN 'dim_reference'
       WHEN event_time IS NULL OR event_id IS NULL OR LENGTH(TRIM(event_id))=0
         OR ingest_order IS NULL
         OR NOT REGEXP_CONTAINS(COALESCE(entity_id,''),r'^E(0[1-9]|1[0-2])$')
         OR NOT REGEXP_CONTAINS(COALESCE(account_token,''),r'^SIM-E[0-9]{2}-D[0-9]{2}$')
         OR COALESCE(currency,'') NOT IN ('PEN','USD')
         OR COALESCE(operation,'') NOT IN ('CASH_OUT','TRANSFER') THEN 'invalid_contract' END AS motivo
FROM `lumina_bronze.events_batch` e LEFT JOIN distritos d ON e.district_id=d.district_id
WHERE DATE(event_time,'UTC') BETWEEN @desde AND @hasta OR event_time IS NULL;

ASSERT (SELECT COUNT(*)>0 FROM entrada) AS 'Sin eventos para el periodo';
ASSERT (SELECT COUNT(*)=COUNT(DISTINCT ingest_order) FROM entrada WHERE motivo IS NULL)
  AS 'Orden de ingesta repetido entre eventos validos';

CREATE TEMP TABLE ordenados AS
SELECT *, ROW_NUMBER() OVER w AS orden, FIRST_VALUE(payload) OVER w AS original
FROM (SELECT *, TO_JSON_STRING(STRUCT(event_time,district_id,account_token,operation,currency,amount_cents,schema_version)) AS payload
      FROM entrada WHERE motivo IS NULL)
WINDOW w AS (PARTITION BY entity_id,event_id ORDER BY ingest_order);

CREATE TEMP TABLE rechazos AS
SELECT business_date, ingest_order, event_id, motivo FROM entrada WHERE motivo IS NOT NULL
UNION ALL
SELECT business_date, ingest_order, event_id, 'same_id_different_payload'
FROM ordenados WHERE orden>1 AND payload<>original;

CREATE TEMP TABLE aceptados AS
SELECT o.business_date,o.event_id,o.entity_id,o.district_id,o.operation,o.currency,o.amount_cents,
  d.region_code,c.holiday_flag,c.daily_context_index
FROM ordenados o JOIN distritos d USING(district_id)
LEFT JOIN contexto c ON o.business_date=c.business_date AND o.district_id=c.district_id
WHERE o.orden=1;
ASSERT (SELECT COUNT(*)>0 AND COUNTIF(holiday_flag IS NULL OR daily_context_index IS NULL)=0
  FROM aceptados) AS 'Sin aceptados o faltan datos de contexto';
ASSERT (SELECT COUNT(*) FROM entrada) = (SELECT COUNT(*) FROM aceptados)
  + (SELECT COUNT(*) FROM rechazos) + (SELECT COUNT(*) FROM ordenados WHERE orden>1 AND payload=original)
  AS 'Los resultados no explican todos los registros recibidos';

CREATE TEMP TABLE conciliados AS
WITH calculados AS (
 SELECT business_date,entity_id,currency,COUNT(*) n,SUM(CAST(amount_cents AS NUMERIC)) amount_cents
 FROM aceptados GROUP BY business_date,entity_id,currency
)
SELECT business_date,entity_id,currency,c.n esperado_n,a.n obtenido_n,
 c.amount_cents esperado_centimos,a.amount_cents obtenido_centimos,
 IF(c.n=a.n AND c.amount_cents=a.amount_cents,'OK','DIFERENCIA') estado
FROM cierres c FULL OUTER JOIN calculados a USING(business_date,entity_id,currency);
ASSERT (SELECT COUNT(*)>0 AND COUNTIF(estado<>'OK')=0 FROM conciliados) AS 'Cierre no conciliado';

CREATE TEMP TABLE hechos AS
SELECT business_date,district_id,currency,operation,COUNT(*) AS operaciones,
 SUM(CAST(amount_cents AS NUMERIC)) AS monto_centimos
FROM aceptados GROUP BY business_date,district_id,currency,operation;
ASSERT (SELECT COUNT(*) FROM (
 SELECT currency,COUNT(*) n,SUM(CAST(amount_cents AS NUMERIC)) m FROM aceptados GROUP BY currency
 EXCEPT DISTINCT
 SELECT currency,SUM(operaciones),SUM(monto_centimos) FROM hechos GROUP BY currency
))=0 AS 'Oro cambia conteos o montos por moneda';

CREATE OR REPLACE TABLE `lumina_p2_plata.eventos_depurados`
PARTITION BY business_date CLUSTER BY entity_id,district_id
OPTIONS(description='Eventos aceptados, enriquecidos y sin token de cuenta.') AS SELECT * FROM aceptados;
CREATE OR REPLACE TABLE `lumina_p2_plata.cuarentena_lote`
OPTIONS(description='Un registro por rechazo. Motivo sin contenido original.') AS SELECT * FROM rechazos;
CREATE OR REPLACE TABLE `lumina_p2_plata.conciliacion`
OPTIONS(description='Control de cierre por dia, entidad y moneda.') AS SELECT * FROM conciliados;

CREATE OR REPLACE TABLE `lumina_p2_oro.dim_fecha` AS
SELECT business_date, EXTRACT(YEAR FROM business_date) AS anio,
 EXTRACT(MONTH FROM business_date) AS mes
FROM UNNEST(GENERATE_DATE_ARRAY(@desde,@hasta)) AS business_date;
CREATE OR REPLACE TABLE `lumina_p2_oro.dim_distrito` AS SELECT * FROM distritos;
CREATE OR REPLACE TABLE `lumina_p2_oro.dim_operacion` AS
SELECT 'CASH_OUT' AS operation, 'Retiro' AS descripcion
UNION ALL SELECT 'TRANSFER','Transferencia';
CREATE OR REPLACE TABLE `lumina_p2_oro.contexto_dia_distrito` AS SELECT * FROM contexto;
CREATE OR REPLACE TABLE `lumina_p2_oro.fact_operaciones_dia`
PARTITION BY business_date CLUSTER BY district_id,currency
OPTIONS(require_partition_filter=true,description='Hecho diario por distrito, moneda y tipo de operacion.')
AS SELECT * FROM hechos;

SELECT @desde AS desde, @hasta AS hasta, (SELECT COUNT(*) FROM entrada) AS recibidos,
 (SELECT COUNT(*) FROM aceptados) AS aceptados,
 (SELECT COUNT(*) FROM ordenados WHERE orden>1 AND payload=original) AS reenvios_identicos,
 (SELECT COUNT(*) FROM rechazos) AS cuarentena,
 (SELECT COUNT(*) FROM conciliados) AS cierres_ok,
 (SELECT COUNT(*) FROM hechos) AS filas_oro;
