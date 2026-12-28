# Lumina Bank G03 · Kit de la Entrega 2

Usar con Guia_Ejecucion_Entrega_2_G03_GCP.docx y el proyecto lumina-demo-g03. El kit reutiliza las cuatro tablas Bronze de Entrega 1 y la muestra PaySim cuando está disponible.

- entrega2.sh orquesta la ejecución y guarda salidas en salida/.
- sql/00_recursos.sql prepara tres datasets P2 en US.
- sql/01_lote.sql y 02_control_lote.sql transforman, concilian y verifican el lote.
- sql/03_paysim.sql reproduce el cruce de la muestra disponible.
- sql/04_control_stream.sql y 05_gobierno.sql verifican la demostración y el esquema.
- stream/ contiene el servicio Cloud Run. demo.py publica seis mensajes sintéticos.

Ejecutar un paso a la vez. Los trabajos de BigQuery incluyen ID propio y un límite de lectura configurado de 1 GiB. Revisar crédito y permisos antes de desplegar.
