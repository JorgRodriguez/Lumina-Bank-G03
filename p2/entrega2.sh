#!/usr/bin/env bash
set -Eeuo pipefail
cd -- "$(dirname -- "$0")"
PROJECT_ID="${PROJECT_ID:?Define PROJECT_ID}"
[[ "$PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || { echo 'ID de proyecto inválido.' >&2; exit 1; }
REGION=us-central1
SERVICE=lumina-e2-transformador
TOPIC=lumina-e2-transacciones
SUB=lumina-e2-push
RUN_EMAIL="lumina-e2-run@${PROJECT_ID}.iam.gserviceaccount.com"
PUSH_EMAIL="lumina-e2-push@${PROJECT_ID}.iam.gserviceaccount.com"
BUILD_EMAIL="lumina-e2-build@${PROJECT_ID}.iam.gserviceaccount.com"
DESDE=2026-12-14
HASTA=2026-12-17
mkdir -p salida

g() { gcloud --project="$PROJECT_ID" "$@"; }
b() { bq --project_id="$PROJECT_ID" --location=US "$@"; }

sql() {
  local nombre="$1" archivo="$2" job
  shift 2
  job="lumina_e2_${nombre}_$(date -u +%Y%m%dT%H%M%S)_${RANDOM}"
  printf 'Proyecto: %s | Ubicacion: US | Job ID: %s\n' "$PROJECT_ID" "$job" | tee "salida/${job}.txt"
  b --job_id="$job" query --use_legacy_sql=false --maximum_bytes_billed=1073741824 \
    --use_cache=false --max_rows=25 "$@" < "$archivo" 2>&1 | tee -a "salida/${job}.txt"
  printf 'OK. Registro: salida/%s.txt\n' "$job"
}

crear_cuenta() {
  local nombre="$1" correo salida estado
  correo="${nombre}@${PROJECT_ID}.iam.gserviceaccount.com"
  if g iam service-accounts describe "$correo" --format='value(email)' >/dev/null 2>&1; then
    return 0
  fi
  if salida=$(g iam service-accounts create "$nombre" --display-name="$nombre" 2>&1); then
    printf '%s\n' "$salida"
    return 0
  else
    estado=$?
  fi
  if [[ "$salida" == *ALREADY_EXISTS* || "$salida" == *'already exists'* ]]; then
    printf 'Se reutiliza la cuenta %s.\n' "$correo"
    return 0
  fi
  printf '%s\n' "$salida" >&2
  return "$estado"
}

asignar_permiso_iam() {
  local espera salida estado
  for espera in 5 10 20 40 60 0; do
    if salida=$(g "$@" 2>&1); then
      printf '%s\n' "$salida"
      return 0
    else
      estado=$?
    fi
    if [[ "$espera" -eq 0 || "$salida" != *INVALID_ARGUMENT* ||
          "$salida" != *'Service account '* || "$salida" != *'does not exist'* ]]; then
      printf '%s\n' "$salida" >&2
      return "$estado"
    fi
    printf 'Esperando %s s para que IAM reconozca la cuenta.\n' "$espera" >&2
    sleep "$espera"
  done
}

case "${1:-}" in
  verificar)
    g auth list --filter=status:ACTIVE --format='value(account)'
    g projects describe "$PROJECT_ID" --format='table(projectId,name,lifecycleState)'
    b ls --max_results=50 "$PROJECT_ID:lumina_bronze"
    for tabla in events_batch districts context_daily closures; do
      b show "${PROJECT_ID}:lumina_bronze.${tabla}"
    done
    ;;
  recursos) sql recursos sql/00_recursos.sql ;;
  lote|control_lote)
    if [[ "$1" == lote ]]; then archivo=sql/01_lote.sql; else archivo=sql/02_control_lote.sql; fi
    sql "$1" "$archivo" --parameter="desde:DATE:$DESDE" --parameter="hasta:DATE:$HASTA"
    ;;
  paysim) sql paysim sql/03_paysim.sql ;;
  gobierno) sql gobierno sql/05_gobierno.sql ;;
  apis)
    g services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com \
      pubsub.googleapis.com bigquery.googleapis.com iam.googleapis.com iamcredentials.googleapis.com \
      cloudresourcemanager.googleapis.com storage.googleapis.com
    ;;
  identidades)
    crear_cuenta lumina-e2-run
    crear_cuenta lumina-e2-push
    crear_cuenta lumina-e2-build
    asignar_permiso_iam projects add-iam-policy-binding "$PROJECT_ID" --member="serviceAccount:$BUILD_EMAIL" \
      --role=roles/run.builder --condition=None >/dev/null
    number=$(g projects describe "$PROJECT_ID" --format='value(projectNumber)')
    g beta services identity create --service=pubsub.googleapis.com
    asignar_permiso_iam iam service-accounts add-iam-policy-binding "$PUSH_EMAIL" \
      --member="serviceAccount:service-${number}@gcp-sa-pubsub.iam.gserviceaccount.com" \
      --role=roles/iam.serviceAccountTokenCreator --condition=None >/dev/null
    printf 'GRANT `roles/bigquery.dataEditor` ON SCHEMA `lumina_p2_stream` TO "serviceAccount:%s";\n' \
      "$RUN_EMAIL" > salida/permiso_runtime.sql
    sql permiso_runtime salida/permiso_runtime.sql
    ;;
  desplegar)
    g run deploy "$SERVICE" --source=./stream --region="$REGION" \
      --build-service-account="projects/$PROJECT_ID/serviceAccounts/$BUILD_EMAIL" \
      --service-account="$RUN_EMAIL" --ingress=internal --no-allow-unauthenticated \
      --min=0 --max=2 --concurrency=8 --timeout=30s --memory=512Mi --set-env-vars="PROJECT_ID=$PROJECT_ID"
    ;;
  conectar)
    url=$(g run services describe "$SERVICE" --region="$REGION" --format='value(status.url)')
    [[ "$url" == https://*.run.app ]] || { echo 'No hay URL predeterminada de Cloud Run.' >&2; exit 1; }
    g run services add-iam-policy-binding "$SERVICE" --region="$REGION" \
      --member="serviceAccount:$PUSH_EMAIL" --role=roles/run.invoker --condition=None >/dev/null
    if ! g pubsub topics describe "$TOPIC" --format='value(name)' >/dev/null 2>&1; then
      g pubsub topics create "$TOPIC"
    fi
    if g pubsub subscriptions describe "$SUB" --format='value(name)' >/dev/null 2>&1; then
      actual=$(g pubsub subscriptions describe "$SUB" --format='value(topic)')
      [[ "$actual" == "projects/$PROJECT_ID/topics/$TOPIC" ]] || { echo 'La suscripcion tiene otro tema.' >&2; exit 1; }
      g pubsub subscriptions update "$SUB" --push-endpoint="$url" \
        --push-auth-service-account="$PUSH_EMAIL" --push-auth-token-audience="$url" \
        --ack-deadline=30 --message-retention-duration=1d --expiration-period=2d
    else
      g pubsub subscriptions create "$SUB" --topic="$TOPIC" --push-endpoint="$url" \
        --push-auth-service-account="$PUSH_EMAIL" --push-auth-token-audience="$url" \
        --ack-deadline=30 --message-retention-duration=1d --expiration-period=2d
    fi
    g pubsub subscriptions describe "$SUB" --format=yaml | tee salida/suscripcion.yaml
    ;;
  publicar) python3 demo.py "$PROJECT_ID" ;;
  control_stream)
    demo="${2:-}"
    if [[ -z "$demo" ]] && [[ -r salida/ultima_demo.txt ]]; then demo=$(<salida/ultima_demo.txt); fi
    [[ "$demo" =~ ^E2-[0-9]{8}T[0-9]{6}-[0-9a-f]{6}$ ]] || { echo 'Falta el DEMO_ID valido.' >&2; exit 1; }
    echo "DEMO_ID=$demo"
    sql control_stream sql/04_control_stream.sql --parameter="demo:STRING:$demo"
    ;;
  *)
    echo 'Uso: bash entrega2.sh {verificar|recursos|lote|control_lote|paysim|gobierno|apis|identidades|desplegar|conectar|publicar|control_stream [DEMO_ID]}'
    exit 2
    ;;
esac

