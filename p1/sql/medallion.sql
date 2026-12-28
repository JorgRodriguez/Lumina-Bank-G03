ASSERT (SELECT COUNT(*)=COUNT(DISTINCT district_id) FROM `lumina_bronze.districts`) AS 'Catálogo de distritos duplicado';
ASSERT (SELECT COUNT(*)=COUNT(DISTINCT TO_JSON_STRING(STRUCT(business_date,district_id))) FROM `lumina_bronze.context_daily`) AS 'Contexto duplicado por fecha y distrito';
ASSERT (SELECT COUNT(*)=COUNT(DISTINCT TO_JSON_STRING(STRUCT(business_date,entity_id,currency))) FROM `lumina_bronze.closures`) AS 'Cierre duplicado por fecha, entidad y moneda';

CREATE TEMP TABLE staged AS
SELECT e.*, DATE(e.event_time) AS business_date,
  CASE WHEN COALESCE(e.schema_version,0)<>1 THEN 'schema_version'
       WHEN COALESCE(e.amount_cents,0)<=0 THEN 'amount_cents'
       WHEN d.district_id IS NULL THEN 'dim_reference'
       WHEN e.event_time IS NULL OR e.event_id IS NULL
         OR NOT REGEXP_CONTAINS(COALESCE(e.entity_id,''),r'^E(0[1-9]|1[0-2])$')
         OR NOT REGEXP_CONTAINS(COALESCE(e.account_token,''),r'^SIM-E[0-9]{2}-D[0-9]{2}$')
         OR COALESCE(e.currency,'') NOT IN ('USD','PEN')
         OR COALESCE(e.operation,'') NOT IN ('CASH_OUT','TRANSFER') THEN 'invalid_contract'
  END AS reject_reason
FROM `lumina_bronze.events_batch` e LEFT JOIN `lumina_bronze.districts` d USING (district_id);

CREATE TEMP TABLE numbered AS
SELECT *, ROW_NUMBER() OVER w AS arrival, FIRST_VALUE(payload) OVER w AS initial_payload
FROM (SELECT *, TO_JSON_STRING(STRUCT(event_time,district_id,account_token,operation,currency,amount_cents,schema_version)) AS payload
      FROM staged WHERE reject_reason IS NULL)
WINDOW w AS (PARTITION BY entity_id,event_id ORDER BY ingest_order);

CREATE OR REPLACE TABLE `lumina_silver.quarantine` AS
SELECT ingest_order,event_id,reject_reason FROM staged WHERE reject_reason IS NOT NULL
UNION ALL
SELECT ingest_order,event_id,'same_id_different_payload' FROM numbered WHERE arrival>1 AND payload<>initial_payload;

CREATE OR REPLACE TABLE `lumina_silver.events`
PARTITION BY business_date CLUSTER BY entity_id,district_id
OPTIONS (require_partition_filter=true) AS
SELECT * EXCEPT (arrival,payload,initial_payload,reject_reason) FROM numbered WHERE arrival=1;

CREATE TEMP TABLE actual AS
SELECT business_date,entity_id,currency,COUNT(*) AS n,SUM(amount_cents) AS amount_cents
FROM numbered WHERE arrival=1 GROUP BY business_date,entity_id,currency;

CREATE OR REPLACE TABLE `lumina_silver.reconciliation` AS
SELECT business_date,entity_id,currency,c.n AS expected_n,a.n AS loaded_n,
  c.amount_cents AS expected_cents,a.amount_cents AS loaded_cents,
  IF(c.n=a.n AND c.amount_cents=a.amount_cents,'OK','ERROR') AS status
FROM `lumina_bronze.closures` c FULL OUTER JOIN actual a USING (business_date,entity_id,currency);

ASSERT (SELECT COUNTIF(status='ERROR')=0 AND COUNT(*)>0 FROM `lumina_silver.reconciliation`) AS 'Cierre no conciliado';

CREATE TEMP TABLE aggregate_result AS
WITH totals AS (SELECT business_date,district_id,currency,COUNT(*) AS n,SUM(amount_cents) AS amount_cents
FROM numbered WHERE arrival=1 GROUP BY business_date,district_id,currency)
SELECT t.*,c.holiday_flag,c.daily_context_index
FROM totals t LEFT JOIN `lumina_bronze.context_daily` c USING (business_date,district_id);

ASSERT (SELECT COUNTIF(holiday_flag IS NULL OR daily_context_index IS NULL)=0 FROM aggregate_result) AS 'Cobertura de contexto insuficiente';
ASSERT ((SELECT SUM(n) FROM aggregate_result)=(SELECT COUNTIF(arrival=1) FROM numbered)) AS 'Conteo no conservado';

CREATE OR REPLACE TABLE `lumina_gold.operations_daily`
PARTITION BY business_date CLUSTER BY district_id,currency
OPTIONS (require_partition_filter=true) AS SELECT * FROM aggregate_result;

SELECT (SELECT COUNT(*) FROM staged) AS received,
       COUNTIF(arrival=1) AS accepted, COUNTIF(arrival>1 AND payload=initial_payload) AS replays,
       (SELECT COUNT(*) FROM `lumina_silver.quarantine`) AS quarantined,
       (SELECT COUNTIF(status='OK') FROM `lumina_silver.reconciliation`) AS reconciled_groups,
       (SELECT COUNT(*) FROM aggregate_result) AS gold_rows FROM numbered;
