def batch(project):
    return """
        SELECT currency, COUNT(*) AS filas_oro, SUM(operaciones) AS operaciones,
               SUM(monto_centimos) AS monto_centimos
        FROM TABLE_BATCH
        WHERE business_date BETWEEN @desde AND @hasta
        GROUP BY currency ORDER BY currency
    """.replace("TABLE_BATCH", chr(96) + f"{project}.lumina_p2_oro.fact_operaciones_dia" + chr(96))


def stream(project):
    query = """
        SELECT
          (SELECT COUNT(DISTINCT message_id) FROM VALID
           WHERE demo_id=@demo AND processed_at>=TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 48 HOUR))
            AS mensajes_validos,
          (SELECT COUNTIF(versiones=1) FROM KEYS WHERE demo_id=@demo) AS claves_publicables,
          (SELECT COUNTIF(versiones>1) FROM KEYS WHERE demo_id=@demo) AS claves_conflictivas,
          (SELECT COUNT(DISTINCT message_id) FROM INVALID
           WHERE demo_id=@demo AND processed_at>=TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 48 HOUR))
            AS mensajes_invalidos,
          ARRAY(SELECT AS STRUCT window_start, district_id, currency, operaciones,
                     monto_centimos, senales_revision
                FROM WINDOWS WHERE demo_id=@demo ORDER BY window_start,district_id,currency LIMIT 100)
            AS ventanas
    """
    for marker, obj in (
        ("INVALID", "cuarentena"), ("VALID", "eventos_validos"),
        ("KEYS", "v_claves_48h"), ("WINDOWS", "v_operacion_5m")
    ):
        query = query.replace(marker, chr(96) + f"{project}.lumina_p2_stream.{obj}" + chr(96))
    return query

