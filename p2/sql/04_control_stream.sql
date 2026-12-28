SELECT @demo AS demo_id,
 (SELECT COUNT(DISTINCT message_id) FROM `lumina_p2_stream.eventos_validos`
  WHERE processed_at >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(),INTERVAL 48 HOUR) AND demo_id=@demo) AS mensajes_validos,
 (SELECT COUNTIF(versiones=1) FROM `lumina_p2_stream.v_claves_48h` WHERE demo_id=@demo) AS claves_publicables,
 (SELECT COUNTIF(versiones>1) FROM `lumina_p2_stream.v_claves_48h` WHERE demo_id=@demo) AS claves_conflictivas,
 (SELECT COUNT(DISTINCT message_id) FROM `lumina_p2_stream.cuarentena`
  WHERE processed_at >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(),INTERVAL 48 HOUR) AND demo_id=@demo) AS mensajes_invalidos;

SELECT demo_id,window_start,district_id,currency,operaciones,monto_centimos,senales_revision
FROM `lumina_p2_stream.v_operacion_5m` WHERE demo_id=@demo ORDER BY window_start;

SELECT event_id,versiones,entregas,primera.risk_signal AS senal,primera.message_id AS message_id,
 primera.publish_time,primera.processed_at,
 TIMESTAMP_DIFF(primera.processed_at,primera.publish_time,MILLISECOND) AS ms_pub_a_inicio_proceso
FROM `lumina_p2_stream.v_claves_48h` WHERE demo_id=@demo ORDER BY event_id;

SELECT reject_reason, COUNT(DISTINCT message_id) AS mensajes
FROM `lumina_p2_stream.cuarentena`
WHERE processed_at >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(),INTERVAL 48 HOUR) AND demo_id=@demo
GROUP BY reject_reason ORDER BY reject_reason;
