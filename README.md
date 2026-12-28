# Lumina Bank | Conciliación bancaria y control de eventos en Google Cloud

**Proyecto académico del Grupo 03 · Ingeniería de datos · Datos sintéticos**

¿Cómo puede Finanzas consultar un cierre por moneda y cómo puede Operaciones
detectar importes contradictorios sin contar dos veces la misma transacción?
El prototipo expone ambos resultados mediante una API de lectura autenticada.

- **Lote:** 796 registros de entrada, 768 operaciones aceptadas y 96 cierres conformes.
- **Eventos:** seis mensajes, dos operaciones publicables por S/ 1 275 y una señal de revisión.
- **Presupuesto anual:** USD 16 708,08 en el escenario base y USD 22 934,14 en el alto.

## Primera ejecución local

```bash
bash tools/verificar_entrega.sh
```
Requiere Bash y Python 3.10 o superior. Funciona sin credenciales de Google Cloud.
Las pruebas HTTP usan respuestas simuladas y las verificaciones de datos leen
muestras del laboratorio. Los identificadores de mensajes y trabajos de BigQuery
se sustituyeron por referencias locales. Los originales están en el informe.

## Arquitectura

```mermaid
flowchart TD
    A["Eventos sintéticos"] --> B["Pub/Sub"]
    B --> C["Cloud Run de transformación"]
    C --> D["BigQuery: eventos y cuarentena"]
    D --> E["Vistas de 48 horas y 5 minutos"]
    F["Archivos de cierre"] --> G["Cloud Storage"]
    G --> H["BigQuery: conciliación y tabla Oro"]
    H --> I["API de Cloud Run con IAM"]
    E --> I
    I --> J["Finanzas y Operaciones"]
```

El servicio rechaza fechas inválidas, conserva la moneda y usa parámetros SQL.
El caso de prueba incluye un duplicado, dos versiones incompatibles de una clave
y un importe negativo. La vista publica una sola versión por clave sin conflicto.
Los retiros de al menos S/ 1 000 generan una señal para el analista.

## Reproducción en Google Cloud

La base del laboratorio requiere recursos de P1 y P2. Sustituye el proyecto
de ejemplo por uno autorizado y revisa los nombres de recursos y la facturación.
La plantilla académica conserva servicios de Cloud Run en us-central1 y BigQuery en US.
Para iniciar desde cero, revisa p1/README.md y p2/README.md. En P1 genera los datos,
verifica y revisa el plan de Terraform antes de aplicarlo. Ejecuta lote y procesar.
En P2 crea los recursos, procesa el lote y configura las identidades, el transformador
y la suscripción. Para una API ya desplegada, sigue la sección de sustentación.

## Requisitos

- Proyecto GCP del grupo con facturación y etapa P2 verificadas. BigQuery en US y Cloud Run en us-central1.
- Cuenta autorizada para administrar los permisos estrictamente necesarios, desplegar desde código y ejecutar la demo.
- Cloud Shell y código descomprimido. El repositorio incluye P2 para recuperar sus componentes según su guía y el estado previo de P1.

## Inicio rápido

```bash
export PROJECT_ID=tu-proyecto-gcp
bash entrega3_g03.sh verificar
bash entrega3_g03.sh permisos
bash entrega3_g03.sh desplegar
bash entrega3_g03.sh invocador
bash entrega3_g03.sh acceso
bash entrega3_g03.sh lote
bash entrega3_g03.sh publicar
bash entrega3_g03.sh stream
bash entrega3_g03.sh evidencias
python3 costos/calcular.py
```

Cada instrucción se ejecuta por separado después de comprobar el resultado anterior. El despliegue crea una API nueva. El servicio de eventos de P2 sigue siendo la entrada de Pub/Sub. La API requiere identidad y otorga lectura a su identidad técnica mediante permisos de BigQuery en objetos concretos. Los usuarios de la API reciben agregados sin identificadores de transacciones, mensajes o cuentas.

## Estructura

- `api/`: Aplicación Python, consultas de solo lectura y Dockerfile.
- `entrega3_g03.sh`: comprobaciones, IAM, despliegue, pruebas HTTP y evidencias.
- `p1/`: scripts y Terraform de la Entrega 1 para recuperar las fuentes sintéticas del laboratorio.
- `p2/`: código de la Entrega 2, incluido el publicador sintético.
- `tools/`: comprobaciones de resultados esperados de la demo.
- `costos/`: supuestos editables en JSON y calculadora en Python.

Para comprobar localmente el contrato HTTP con un backend simulado, ejecuta `python3 tools/pruebas_locales.py`.

## Endpoints

- `GET /v1/salud` comprueba que la aplicación responde.
- `GET /v1/lote?desde=2026-12-14&hasta=2026-12-17` agrega hechos por moneda.
- `GET /v1/stream?demo_id=...` resume el control de una demostración reciente y las ventanas de cinco minutos.

Los importes en céntimos provenientes de BigQuery NUMERIC se serializan como texto, preservando precisión. Las consultas usan parámetros y un techo individual de 1 GiB facturable. Los JSON contienen Job IDs. La vista de streaming reevalúa las últimas 48 horas, por lo cual hay que usar un DEMO_ID nuevo en la sustentación.

## Evidencias y publicación

`salida-p3/` se conserva en Cloud Shell y se excluye de Git. Tampoco se versionan tokens, capturas, datos, archivos de configuración local ni estados de Terraform. Comparte el repositorio con el docente según las instrucciones del curso. La ejecución en el proyecto y la demostración en vivo se acreditan con capturas de la corrida correspondiente.

## Costos

Modelo de planificación estimado en USD brutos. Hereda los supuestos de P1 y calcula aparte la exposición P3. Las lecturas de API se presupuestan adicionales a las 12/24 TiB de P1. Los supuestos de volumen, uso, precio regional y tiempo de proceso requieren recalibración con un piloto. No equivale a una factura.


## Sustentación y versión de entrega

La revisión académica integra el ajuste de permisos por objeto y la ruta de salud
`/v1/salud`. El rechazo sin token guardado en sin-token.txt confirma la ruta de la segunda
revisión. Esta copia integra la corrección documentada en el kit del grupo. Verifica la ruta con el servicio activo antes de la clase.
`entrega3.sh` delega en `entrega3_g03.sh`. La API requiere autenticación.

Para una demo con el servicio ya operativo, define PROJECT_ID, verifica que la cuenta
activa tenga permiso de invocación y ejecuta desde la raíz:
```bash
export PROJECT_ID=tu-proyecto-gcp
bash entrega3_g03.sh verificar
bash entrega3_g03.sh acceso
bash entrega3_g03.sh lote
bash entrega3_g03.sh publicar
bash entrega3_g03.sh stream
```
Si la consulta demora, repite solo `stream` con el mismo identificador. Las vistas
filtran las últimas 48 h de procesamiento. Verifica vigencia de las tablas, filtros
de suscripción y recursos antes de clase. La tabla de referencia exige la partición
por fecha. El código P1 y P2 requiere
preparar los recursos en el orden de sus respectivas entregas. Evita crear
infraestructura duplicada si ya existe. Los comandos de despliegue requieren
facturación, permisos y cuentas técnicas. Usa el estado Terraform de tu entorno.

## Prueba sin credenciales

Desde la raíz, con Python 3.10 o superior y Bash:
```bash
bash tools/verificar_entrega.sh
```
El verificador ejecuta las pruebas del contrato con respuestas simuladas, contrasta
las salidas históricas seleccionadas de P3 y calcula ambos escenarios.
En `muestras/` se incluyen solo resultados de laboratorio y la publicación
asociada al mismo DEMO_ID. Las fotos y los registros completos acompañan el informe.
El archivo `costos/supuestos.json` permite editar volúmenes, meses y tarifas.
El cálculo es un presupuesto bruto a consumo mensual constante.


## Fuentes de implementación

- [Google Cloud Run](https://docs.cloud.google.com/run/docs/authenticating/developers)
- [Pub/Sub y suscripciones push](https://docs.cloud.google.com/pubsub/docs/push)
- [BigQuery y consultas parametrizadas](https://docs.cloud.google.com/bigquery/docs/parameterized-queries)
- [Precios de Cloud Run](https://cloud.google.com/run/pricing) y [BigQuery](https://cloud.google.com/bigquery/pricing)
