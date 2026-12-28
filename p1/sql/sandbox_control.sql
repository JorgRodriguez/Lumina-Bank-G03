-- Consulta de lectura para BigQuery Sandbox. No crea tablas ni publica resultados.
-- Usa las cuatro tablas cargadas en lumina_bronze desde archivos locales.
WITH staged AS (
  SELECT e.*, DATE(e.event_time) AS business_date,
    CASE
      WHEN COALESCE(e.schema_version, 0) <> 1 THEN 'schema_version'
      WHEN COALESCE(e.amount_cents, 0) <= 0 THEN 'amount_cents'
      WHEN d.district_id IS NULL THEN 'dim_reference'
      WHEN e.event_time IS NULL OR e.event_id IS NULL
        OR NOT REGEXP_CONTAINS(COALESCE(e.entity_id, ''), r'^E(0[1-9]|1[0-2])$')
        OR NOT REGEXP_CONTAINS(COALESCE(e.account_token, ''), r'^SIM-E[0-9]{2}-D[0-9]{2}$')
        OR COALESCE(e.currency, '') NOT IN ('USD', 'PEN')
        OR COALESCE(e.operation, '') NOT IN ('CASH_OUT', 'TRANSFER')
        THEN 'invalid_contract'
    END AS reject_reason
  FROM `lumina_bronze.events_batch` AS e
  LEFT JOIN `lumina_bronze.districts` AS d USING (district_id)
), valid AS (
  SELECT *, TO_JSON_STRING(STRUCT(
    event_time, district_id, account_token, operation, currency, amount_cents, schema_version
  )) AS payload
  FROM staged
  WHERE reject_reason IS NULL
), numbered AS (
  SELECT *, ROW_NUMBER() OVER w AS arrival, FIRST_VALUE(payload) OVER w AS initial_payload
  FROM valid
  WINDOW w AS (PARTITION BY entity_id, event_id ORDER BY ingest_order)
), first_events AS (
  SELECT * FROM numbered WHERE arrival=1
), actual AS (
  SELECT business_date, entity_id, currency, COUNT(*) AS n, SUM(amount_cents) AS amount_cents
  FROM first_events
  GROUP BY business_date, entity_id, currency
), checks AS (
  SELECT IF(c.n=a.n AND c.amount_cents=a.amount_cents, 'OK', 'ERROR') AS status
  FROM `lumina_bronze.closures` AS c
  FULL OUTER JOIN actual AS a USING (business_date, entity_id, currency)
), totals AS (
  SELECT business_date, district_id, currency, COUNT(*) AS n
  FROM first_events
  GROUP BY business_date, district_id, currency
), contextual AS (
  SELECT t.*, c.holiday_flag, c.daily_context_index
  FROM totals AS t
  LEFT JOIN `lumina_bronze.context_daily` AS c USING (business_date, district_id)
)
SELECT
  (SELECT COUNT(*) FROM staged) AS recibidos,
  (SELECT COUNT(*) FROM first_events) AS validos,
  (SELECT COUNTIF(arrival>1 AND payload=initial_payload) FROM numbered) AS reenvios,
  (SELECT COUNTIF(reject_reason IS NOT NULL) FROM staged)
    + (SELECT COUNTIF(arrival>1 AND payload<>initial_payload) FROM numbered) AS cuarentena,
  (SELECT COUNTIF(status='OK') FROM checks) AS grupos_conciliados,
  (SELECT COUNTIF(status='ERROR') FROM checks) AS grupos_con_error,
  (SELECT COUNT(*) FROM contextual) AS filas_oro_simuladas,
  (SELECT COUNTIF(holiday_flag IS NULL OR daily_context_index IS NULL) FROM contextual) AS filas_sin_contexto;
