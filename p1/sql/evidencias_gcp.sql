-- Ejecutar cada bloque por separado y conservar su Job ID.
-- E06: cuatro motivos, una fila por motivo en este juego de datos.
SELECT reject_reason AS motivo, COUNT(*) AS registros
FROM `lumina_silver.quarantine`
GROUP BY motivo ORDER BY motivo;

-- E06: resultado esperado 96 en OK.
SELECT status, COUNT(*) AS grupos
FROM `lumina_silver.reconciliation`
GROUP BY status ORDER BY status;

-- E07 y E08: salida publicada; ejecutar también con la identidad lectora.
SELECT business_date, district_id, currency, n, amount_cents, holiday_flag, daily_context_index
FROM `lumina_gold.operations_daily`
WHERE business_date BETWEEN DATE '2026-12-14' AND DATE '2026-12-17'
ORDER BY business_date, district_id, currency
LIMIT 8;

-- E08: ejecutar con la misma identidad lectora sin acceso a plata.
-- El resultado esperado es Access Denied. El filtro evita confundir la prueba
-- de permisos con el requisito técnico de filtrar la partición.
SELECT business_date, event_id
FROM `lumina_silver.events`
WHERE business_date=DATE '2026-12-14'
LIMIT 1;
