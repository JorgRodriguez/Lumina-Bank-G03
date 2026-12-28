CREATE SCHEMA IF NOT EXISTS `lumina_p2_plata`
OPTIONS(location='US', description='Lumina G03 P2. Control y hechos validados de laboratorio.', default_table_expiration_days=30);
CREATE SCHEMA IF NOT EXISTS `lumina_p2_oro`
OPTIONS(location='US', description='Lumina G03 P2. Modelo analitico sin identificadores de cuenta.', default_table_expiration_days=30);
CREATE SCHEMA IF NOT EXISTS `lumina_p2_stream`
OPTIONS(location='US', description='Lumina G03 P2. Registros minimizados y control de streaming.', default_table_expiration_days=30);

CREATE TABLE IF NOT EXISTS `lumina_p2_stream.eventos_validos` (
  demo_id STRING NOT NULL, event_id STRING NOT NULL, entity_id STRING NOT NULL,
  district_id STRING NOT NULL, event_time TIMESTAMP NOT NULL, operation STRING NOT NULL,
  currency STRING NOT NULL, amount_cents INT64 NOT NULL, risk_signal STRING NOT NULL,
  window_start TIMESTAMP NOT NULL, message_id STRING NOT NULL,
  publish_time TIMESTAMP NOT NULL, processed_at TIMESTAMP NOT NULL, rule_version STRING NOT NULL
)
PARTITION BY DATE(processed_at) CLUSTER BY demo_id, entity_id, event_id;

CREATE TABLE IF NOT EXISTS `lumina_p2_stream.cuarentena` (
  demo_id STRING, event_id STRING, message_id STRING NOT NULL,
  reject_reason STRING NOT NULL, processed_at TIMESTAMP NOT NULL
)
PARTITION BY DATE(processed_at) CLUSTER BY demo_id;

CREATE OR REPLACE VIEW `lumina_p2_stream.v_claves_48h` AS
SELECT demo_id, entity_id, event_id, COUNT(*) AS entregas,
  COUNT(DISTINCT TO_JSON_STRING(STRUCT(district_id,event_time,operation,currency,amount_cents))) AS versiones,
  ARRAY_AGG(STRUCT(district_id,event_time,operation,currency,amount_cents,risk_signal,window_start,
    message_id,publish_time,processed_at,rule_version) ORDER BY processed_at,message_id LIMIT 1)[OFFSET(0)] AS primera
FROM `lumina_p2_stream.eventos_validos`
WHERE processed_at >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 48 HOUR)
GROUP BY demo_id, entity_id, event_id;

CREATE OR REPLACE VIEW `lumina_p2_stream.v_operacion_5m` AS
SELECT demo_id, primera.window_start AS window_start, primera.district_id AS district_id,
  primera.currency AS currency, COUNT(*) AS operaciones,
  SUM(CAST(primera.amount_cents AS NUMERIC)) AS monto_centimos,
  COUNTIF(primera.risk_signal='REVISAR_RETIRO_ALTO') AS senales_revision
FROM `lumina_p2_stream.v_claves_48h`
WHERE versiones=1
GROUP BY demo_id,window_start,district_id,currency;
