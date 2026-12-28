# Kit de ejecución de Lumina Bank — Entrega 1

El laboratorio usa 796 eventos sintéticos y conserva el diseño del prototipo de la Entrega 1. Esta carpeta incluye los scripts y Terraform, sin los archivos de evidencia histórica. El bucket del laboratorio nuevo queda en Iowa (us-central1), mientras BigQuery usa US.

Sigue Guia_Ejecucion_Entrega_1_Lumina_Bank_GCP.docx para preparar el proyecto, tomar capturas y decidir la ruta de facturación. El script no inicia un despliegue completo por sí solo. Ejecuta cada fase desde el directorio del kit.

## Datos en cualquier equipo con Python 3.10+ y Bash

```bash
bash cloud_lab.sh datos
```

Si usas Windows sin Bash, ejecuta en PowerShell, con Python 3.10+ disponible:

```powershell
python pipeline.py --out salida
python prepare_cloud.py salida
```

El resultado local se encuentra en salida/evidence_local.json. Al repetir con los mismos datos se espera 796 recibidos, 768 válidos, 24 reenvíos idénticos, 4 cuarentenas, 96 grupos conciliados y 64 filas de oro.

## Modo B en un proyecto GCP de laboratorio con facturación vinculada

En Cloud Shell, configura PROJECT_ID con el ID real del proyecto. Ejecuta las fases en orden. Verificar consulta el tipo técnico de enlace a facturación, pero la consola es necesaria para distinguir Free Trial, cuenta pagada y saldo.

```bash
export PROJECT_ID='tu-id-real-de-gcp'
bash cloud_lab.sh verificar
bash cloud_lab.sh datos
bash cloud_lab.sh plan
terraform -chdir=terraform show -no-color tfplan
bash cloud_lab.sh aplicar
bash cloud_lab.sh lote
bash cloud_lab.sh procesar
bash cloud_lab.sh publicar
bash cloud_lab.sh ver_evento
```

El plan habilita APIs y crea la identidad de servicio de Pub/Sub. Antes de aplicar, revisa el proyecto y los recursos. Guarda el directorio de Terraform y su estado en el Cloud Shell privado del equipo. El lote reemplaza solamente las cuatro tablas de entrada del laboratorio. El SQL vuelve a materializar las tablas plata y oro del proyecto. No ejecutes el kit en producción. La prueba streaming publica un único mensaje por invocación y lo consulta por ID. Las consultas de resultados y acceso están en sql/evidencias_gcp.sql.

Para una prueba real de permisos, el responsable puede definir GOLD_VIEWER con un principal de prueba y sin roles heredados amplios, antes del plan. El módulo asigna Data Viewer en oro y Job User en el proyecto. Si el escaneo gestionado está autorizado, usa Dataplex/Knowledge Catalog siguiendo la guía. La activación de Dataplex no está en el kit y los escaneos pueden facturar.

## BigQuery Sandbox sin facturación

Tras activar Sandbox en BigQuery para el proyecto, carga desde Cloud Shell el juego pequeño y ejecuta la consulta de lectura. Si necesitas usar la consola, carga las cuatro entradas de salida/cloud y salida/bronze en el dataset lumina_bronze. Los esquemas aparecen en la guía.

```bash
bash cloud_lab.sh datos
bash cloud_lab.sh sandbox_lote
bash cloud_lab.sh sandbox_procesar
```

La segunda ruta calcula el resumen en una consulta. Pub/Sub, Cloud Storage y la materialización completa de capas corresponden al Modo B. El script genera un resumen de evidencia local en salida.

## Primer cruce con una fuente del enunciado

Usa un ZIP que contenga el CSV de PaySim o el CSV solo. En Cloud Shell, sube el archivo a tu directorio personal y sustituye paysim1.zip por su nombre exacto.

```bash
bash cloud_lab.sh paysim_datos "$HOME/paysim1.zip"
bash cloud_lab.sh paysim_cargar
bash cloud_lab.sh paysim_cruzar
```

Ejecuta primero lote para disponer de las dimensiones y de su ruta en el bucket. La muestra de hasta 1 000 filas de las primeras 96 horas de PaySim se cruza con catálogo y calendario sintéticos. Revisa que los conteos y montos antes y después coincidan y que filas_sin_contexto sea 0. No se incluyen datos de Kaggle en el ZIP. No se entrena un modelo ni se infiere una tasa de fraude representativa.
