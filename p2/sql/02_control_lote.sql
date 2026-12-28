SELECT estado,COUNT(*) AS grupos FROM `lumina_p2_plata.conciliacion`
GROUP BY estado ORDER BY estado;

SELECT motivo,COUNT(*) AS registros FROM `lumina_p2_plata.cuarentena_lote`
GROUP BY motivo ORDER BY motivo;

SELECT f.currency,COUNT(*) AS filas_oro,SUM(f.operaciones) AS operaciones,
 SUM(f.monto_centimos) AS monto_centimos
FROM `lumina_p2_oro.fact_operaciones_dia` f
WHERE f.business_date BETWEEN @desde AND @hasta GROUP BY f.currency ORDER BY f.currency;

SELECT f.business_date,d.region_code,f.district_id,o.descripcion,f.currency,
 f.operaciones,f.monto_centimos,c.holiday_flag,c.daily_context_index
FROM `lumina_p2_oro.fact_operaciones_dia` f
JOIN `lumina_p2_oro.dim_fecha` a USING(business_date)
JOIN `lumina_p2_oro.dim_distrito` d USING(district_id)
JOIN `lumina_p2_oro.dim_operacion` o USING(operation)
JOIN `lumina_p2_oro.contexto_dia_distrito` c USING(business_date,district_id)
WHERE f.business_date BETWEEN @desde AND @hasta
ORDER BY f.business_date,f.district_id,f.currency,f.operation LIMIT 12;
