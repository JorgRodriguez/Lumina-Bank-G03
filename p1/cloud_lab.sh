#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

usage() {
  printf '%s\n' 'Uso: bash cloud_lab.sh {datos|verificar|plan|aplicar|lote|procesar|publicar|ver_evento|paysim_datos|paysim_cargar|paysim_cruzar|sandbox_lote|sandbox_procesar}'
}

command="${1:-}"
case "$command" in
  datos|verificar|plan|aplicar|lote|procesar|publicar|ver_evento|paysim_datos|paysim_cargar|paysim_cruzar|sandbox_lote|sandbox_procesar) ;;
  *) usage; exit 2 ;;
esac

if [[ "$command" == datos ]]; then
  python3 pipeline.py --out salida
  python3 prepare_cloud.py salida
  exit 0
fi

if [[ "$command" == paysim_datos ]]; then
  : "${2:?Indica el ZIP o CSV original de PaySim como segundo argumento}"
  python3 prepare_paysim.py --source "$2"
  exit 0
fi

: "${PROJECT_ID:?Primero ejecuta export PROJECT_ID=tu-id-de-proyecto}"
if [[ ! "$PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]]; then
  printf '%s\n' 'PROJECT_ID debe contener el ID de GCP, con 6–30 caracteres, no el nombre visible.' >&2
  exit 2
fi
bq_cli=(bq --project_id="$PROJECT_ID" --location=US)
schema_events='event_id:STRING,event_time:TIMESTAMP,entity_id:STRING,district_id:STRING,account_token:STRING,operation:STRING,currency:STRING,amount_cents:INTEGER,schema_version:INTEGER,ingest_order:INTEGER'

verify_billing() {
  local linked
  linked=$(gcloud billing projects describe "$PROJECT_ID" --format='value(billingEnabled)')
  case "${linked,,}" in
    true) printf 'Facturación vinculada para %s. Comprueba el saldo y el tipo de cuenta en consola.\n' "$PROJECT_ID";;
    *) printf '%s\n' 'Facturación no vinculada. Usa sandbox_lote y sandbox_procesar.' >&2; return 1;;
  esac
}

verify_data() {
  test -s salida/cloud/events_indexed.ndjson
  test -s salida/bronze/manifest.json
}

load_batch() {
  local event_uri="$1"
  local bronze_location="$2"
  "${bq_cli[@]}" load --replace --source_format=NEWLINE_DELIMITED_JSON \
    lumina_bronze.events_batch "$event_uri" "$schema_events"
  "${bq_cli[@]}" load --replace --source_format=CSV --skip_leading_rows=1 \
    lumina_bronze.districts "$bronze_location/districts.csv" 'district_id:STRING,region_code:STRING'
  "${bq_cli[@]}" load --replace --source_format=CSV --skip_leading_rows=1 \
    lumina_bronze.context_daily "$bronze_location/context_daily.csv" \
    'business_date:DATE,district_id:STRING,holiday_flag:INTEGER,daily_context_index:INTEGER'
  "${bq_cli[@]}" load --replace --source_format=CSV --skip_leading_rows=1 \
    lumina_bronze.closures "$bronze_location/closures.csv" \
    'business_date:DATE,entity_id:STRING,currency:STRING,n:INTEGER,amount_cents:INTEGER'
}

case "$command" in
  verificar)
    gcloud projects describe "$PROJECT_ID" --format='table(projectId,name)'
    verify_billing
    terraform version
    ;;
  plan)
    : > terraform/plan_project.txt
    verify_billing
    gcloud services enable bigquery.googleapis.com pubsub.googleapis.com storage.googleapis.com \
      cloudresourcemanager.googleapis.com --project "$PROJECT_ID"
    gcloud beta services identity create --service=pubsub.googleapis.com --project "$PROJECT_ID"
    terraform -chdir=terraform init
    terraform -chdir=terraform validate
    terraform -chdir=terraform plan -input=false -out=tfplan \
      -var="project_id=$PROJECT_ID" -var="gold_viewer=${GOLD_VIEWER:-}"
    printf '%s\n' "$PROJECT_ID" > terraform/plan_project.txt
    ;;
  aplicar)
    verify_billing
    if [[ ! -f terraform/plan_project.txt ]] || [[ "$(cat terraform/plan_project.txt)" != "$PROJECT_ID" ]]; then
      printf '%s\n' 'Prepara un plan para este proyecto antes de aplicar.' >&2
      exit 2
    fi
    terraform -chdir=terraform apply tfplan
    ;;
  lote)
    verify_data
    bucket=$(terraform -chdir=terraform output -raw bucket)
    if [[ "$bucket" != "${PROJECT_ID}-lumina-bronze" ]]; then
      printf '%s\n' 'El bucket del estado de Terraform corresponde a otro proyecto.' >&2
      exit 2
    fi
    run_id=$(date -u +%Y%m%dT%H%M%S)-$$
    base="gs://$bucket/entrega1/$run_id"
    gcloud storage cp salida/bronze/* "$base/original/" --project "$PROJECT_ID"
    gcloud storage cp salida/cloud/events_indexed.ndjson "$base/staging/events_indexed.ndjson" --project "$PROJECT_ID"
    printf 'Ruta del lote: %s\n' "$base"
    load_batch "$base/staging/events_indexed.ndjson" "$base/original"
    printf '%s\n' "$base" > salida/ultimo_lote.txt
    ;;
  procesar)
    "${bq_cli[@]}" query --use_legacy_sql=false --maximum_bytes_billed=1073741824 < sql/medallion.sql
    ;;
  publicar)
    python3 - <<'PY'
import json
from datetime import datetime, timezone
from pathlib import Path
from uuid import uuid4

out = Path("salida")
with (out / "silver" / "publish_sample.ndjson").open(encoding="utf-8") as source:
    event = json.loads(source.readline())
timestamp = datetime.now(timezone.utc).isoformat(timespec="seconds")
event["event_id"] = "EV-LUMINA-" + uuid4().hex[:12]
event["event_time"] = timestamp
path = out / "ultimo_evento.json"
path.write_text(json.dumps(event, separators=(",", ":")) + "\n", encoding="utf-8")
print(f'Evento de evidencia: {event["event_id"]} / UTC: {timestamp}')
PY
    gcloud pubsub topics publish lumina-lab-transactions \
      --project "$PROJECT_ID" --message "$(cat salida/ultimo_evento.json)"
    ;;
  ver_evento)
    read -r event_id event_date < <(python3 -c 'import json; from pathlib import Path; e=json.loads(Path("salida/ultimo_evento.json").read_text()); print(e["event_id"],e["event_time"][:10])')
    "${bq_cli[@]}" query --use_legacy_sql=false --maximum_bytes_billed=1073741824 \
      --parameter="id:STRING:$event_id" --parameter="fecha:DATE:$event_date" \
      'SELECT event_id, MIN(event_time) AS event_time_utc, COUNT(*) AS llegadas
       FROM `lumina_bronze.events_stream`
       WHERE DATE(event_time)=@fecha AND event_id=@id GROUP BY event_id'
    ;;
  paysim_cargar)
    test -s salida/paysim/paysim_sample.csv
    test -s salida/paysim/paysim_manifest.json
    : "${PROJECT_ID:?Define PROJECT_ID}"
    base=$(cat salida/ultimo_lote.txt)
    if [[ "$base" != "gs://${PROJECT_ID}-lumina-bronze/entrega1/"* ]]; then
      printf '%s\n' 'La ruta de lote no corresponde al proyecto seleccionado. Ejecuta la fase lote primero.' >&2
      exit 2
    fi
    gcloud storage cp salida/paysim/paysim_sample.csv salida/paysim/paysim_manifest.json \
      "$base/paysim/" --project "$PROJECT_ID"
    "${bq_cli[@]}" load --replace --source_format=CSV --skip_leading_rows=1 \
      lumina_bronze.paysim_sample "$base/paysim/paysim_sample.csv" \
      'event_id:STRING,source_row:INTEGER,step_hour:INTEGER,operation:STRING,amount_simulated:NUMERIC,fraud_label:INTEGER'
    ;;
  paysim_cruzar)
    "${bq_cli[@]}" query --use_legacy_sql=false --maximum_bytes_billed=1073741824 \
       < sql/integrar_paysim.sql
    ;;
  sandbox_lote)
    verify_data
    if ! "${bq_cli[@]}" show "${PROJECT_ID}:lumina_bronze" >/dev/null; then
      "${bq_cli[@]}" mk --dataset "${PROJECT_ID}:lumina_bronze"
    fi
    load_batch "salida/cloud/events_indexed.ndjson" "salida/bronze"
    ;;
  sandbox_procesar)
    "${bq_cli[@]}" query --use_legacy_sql=false --maximum_bytes_billed=1073741824 < sql/sandbox_control.sql
    ;;
esac
