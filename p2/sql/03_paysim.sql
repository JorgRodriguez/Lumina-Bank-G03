ASSERT (SELECT COUNT(*)>0 AND COUNT(*)=COUNT(DISTINCT event_id)
 AND COUNTIF(source_row IS NULL OR source_row<1 OR step_hour IS NULL OR step_hour NOT BETWEEN 1 AND 96
 OR amount_simulated IS NULL OR amount_simulated<0 OR fraud_label IS NULL OR fraud_label NOT IN (0,1))=0
 FROM `lumina_bronze.paysim_sample`) AS 'Muestra PaySim vacia, duplicada o fuera de contrato';

CREATE TEMP TABLE muestra AS
SELECT *, DATE_ADD(DATE '2026-12-14',INTERVAL DIV(step_hour-1,24) DAY) AS business_date,
 FORMAT('D%02d',MOD(source_row-1,8)+1) AS district_id
FROM `lumina_bronze.paysim_sample`;

CREATE TEMP TABLE cruce AS
SELECT m.event_id,m.business_date,m.district_id,m.operation,m.amount_simulated,m.fraud_label,
 d.region_code,c.holiday_flag,c.daily_context_index
FROM muestra m LEFT JOIN `lumina_p2_oro.dim_distrito` d USING(district_id)
LEFT JOIN `lumina_p2_oro.contexto_dia_distrito` c USING(business_date,district_id);

ASSERT (SELECT COUNT(*) FROM muestra)=(SELECT COUNT(*) FROM cruce)
 AND (SELECT SUM(amount_simulated) FROM muestra)=(SELECT SUM(amount_simulated) FROM cruce)
 AND (SELECT COUNTIF(region_code IS NULL OR holiday_flag IS NULL OR daily_context_index IS NULL) FROM cruce)=0
 AS 'Los totales cambiaron o falta contexto en PaySim';

CREATE OR REPLACE TABLE `lumina_p2_plata.paysim_enriquecido` PARTITION BY business_date
OPTIONS(description='PaySim con fecha y distrito asignados para el laboratorio.') AS SELECT * FROM cruce;

CREATE OR REPLACE TABLE `lumina_p2_oro.fact_paysim_dia` PARTITION BY business_date
OPTIONS(description='PaySim agregado en unidades simuladas; etiquetas retrospectivas.') AS
SELECT business_date,district_id,operation,COUNT(*) operaciones,
 SUM(amount_simulated) monto_simulado,COUNTIF(fraud_label=1) etiquetas_positivas
FROM cruce GROUP BY business_date,district_id,operation;

SELECT (SELECT COUNT(*) FROM muestra) n_entrada, (SELECT COUNT(*) FROM cruce) n_salida,
 (SELECT SUM(amount_simulated) FROM muestra) monto_entrada,
 (SELECT SUM(amount_simulated) FROM cruce) monto_salida,
 (SELECT COUNTIF(fraud_label=1) FROM cruce) etiquetas_positivas,
 (SELECT COUNT(*) FROM `lumina_p2_oro.fact_paysim_dia`) filas_oro;
