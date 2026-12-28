#!/usr/bin/env bash
set -Eeuo pipefail
cd -- "$(dirname -- "$0")"
PROJECT_ID="${PROJECT_ID:?Define PROJECT_ID. Ejemplo: export PROJECT_ID=lumina-demo-g03}"
[[ "$PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || { echo "ID tecnico de proyecto invalido." >&2; exit 2; }
export PROJECT_ID
REGION=us-central1
SERVICE=lumina-e3-consulta
RUNTIME="lumina-e3-api@${PROJECT_ID}.iam.gserviceaccount.com"
BUILD="lumina-e2-build@${PROJECT_ID}.iam.gserviceaccount.com"
BASE_OUTPUT="$PWD/salida-p3"
mkdir -p "$BASE_OUTPUT"

g() { gcloud --project="$PROJECT_ID" "$@"; }
b() { bq --project_id="$PROJECT_ID" --location=US "$@"; }

url() {
  local service_url
  service_url=$(g run services describe "$SERVICE" --region="$REGION" --format="value(status.url)")
  [[ "$service_url" == https://*.run.app ]] || { echo "No se encontro una URL HTTPS de Cloud Run." >&2; return 1; }
  printf "%s\n" "$service_url"
}

allow_job_user() {
  local delay result
  for delay in 5 10 20 40 0; do
    if result=$(g projects add-iam-policy-binding "$PROJECT_ID" --role=roles/bigquery.jobUser \
      --member="serviceAccount:$RUNTIME" --condition=None 2>&1); then return 0; fi
    if [[ "$delay" == 0 || "$result" != *INVALID_ARGUMENT* || "$result" != *"does not exist"* ]]; then
      printf "%s\n" "$result" >&2
      return 1
    fi
    printf "Esperando propagacion de IAM (%ss).\n" "$delay" >&2
    sleep "$delay"
  done
}

allow_data_viewer() {
  local object="$1" delay result
  for delay in 5 10 20 40 60 0; do
    if result=$(b add-iam-policy-binding --table=true --role=roles/bigquery.dataViewer \
      --member="serviceAccount:$RUNTIME" "$PROJECT_ID:$object" 2>&1); then
      printf 'Lectura configurada: %s\n' "$object"
      return 0
    fi
    if [[ "$delay" == 0 || "${result,,}" != *"invalid service account"* ]]; then
      printf 'Fallo al asignar lectura en %s:\n%s\n' "$object" "$result" >&2
      return 1
    fi
    printf 'Esperando que BigQuery reconozca la cuenta para %s (%s s).\n' "$object" "$delay" >&2
    sleep "$delay"
  done
}

permissions() {
  local info email disabled delay
  printf 'Proyecto: %s | Cuenta de servicio: %s\n' "$PROJECT_ID" "$RUNTIME"
  if ! info=$(g iam service-accounts describe "$RUNTIME" --format='value(email,disabled)' 2>&1); then
    if [[ "$info" != *NOT_FOUND* ]]; then
      printf '%s\n' "$info" >&2
      return 1
    fi
    g iam service-accounts create lumina-e3-api --display-name="Lumina P3 API de consulta"
    info=""
    for delay in 5 10 20 40 0; do
      if info=$(g iam service-accounts describe "$RUNTIME" --format='value(email,disabled)' 2>&1); then
        break
      fi
      if [[ "$delay" == 0 || "$info" != *NOT_FOUND* ]]; then
        printf '%s\n' "$info" >&2
        return 1
      fi
      sleep "$delay"
    done
  fi
  read -r email disabled <<< "$info"
  if [[ "$email" != "$RUNTIME" || "${disabled,,}" == true ]]; then
    echo "Revisa la identidad y su estado en IAM. Se detuvo la asignación de permisos." >&2
    return 1
  fi
  allow_job_user
  local object
  for object in lumina_p2_oro.fact_operaciones_dia lumina_p2_stream.eventos_validos \
    lumina_p2_stream.cuarentena lumina_p2_stream.v_claves_48h lumina_p2_stream.v_operacion_5m; do
    allow_data_viewer "$object"
  done
  echo "Permisos tecnicos asignados. Espera su propagacion si el despliegue acaba de empezar."
}

request() {
  local auth="$1" endpoint="$2" path="$3" token
  if [[ "$auth" == yes ]]; then
    token=$(g auth print-identity-token) || return 1
    curl -sS --max-time 45 -o "$path" -w "%{http_code} %{time_total}\n" \
      -H "Authorization: Bearer $token" "$endpoint"
  else
    curl -sS --max-time 45 -o "$path" -w "%{http_code} %{time_total}\n" "$endpoint"
  fi
}

check_http() {
  local auth="$1" expected="$2" endpoint="$3" file="$4" observed code
  observed=$(request "$auth" "$endpoint" "$file") || return 1
  code="${observed%% *}"
  printf "%s UTC | HTTP %s | segundos cliente | %s\n" "$(date -u +%FT%TZ)" "$observed" "$(basename "$file")" | tee -a "$BASE_OUTPUT/http.txt"
  [[ " $expected " == *" $code "* ]] || { echo "HTTP esperado: $expected. Respuesta en $file." >&2; return 1; }
}

case "${1:-}" in
  verificar)
    g projects describe "$PROJECT_ID" --format="table(projectId,lifecycleState)"
    for obj in lumina_p2_oro.fact_operaciones_dia lumina_p2_stream.eventos_validos \
      lumina_p2_stream.cuarentena lumina_p2_stream.v_claves_48h lumina_p2_stream.v_operacion_5m; do
      b show --format=prettyjson "$PROJECT_ID:$obj" > "$BASE_OUTPUT/preflight-${obj##*.}.json"
      printf "Existe BigQuery %s\n" "$obj"
    done
    g pubsub topics describe lumina-e2-transacciones --format="value(name)"
    g pubsub subscriptions describe lumina-e2-push --format="yaml(name,topic,pushConfig.pushEndpoint)"
    g run services describe lumina-e2-transformador --region="$REGION" --format="value(status.url)"
    g iam service-accounts describe "$BUILD" --format="value(email)"
    ;;
  permisos) permissions 2>&1 | tee "$BASE_OUTPUT/permisos.log" ;;
  desplegar)
    g run deploy "$SERVICE" --source="./api" --region="$REGION" \
      --build-service-account="projects/$PROJECT_ID/serviceAccounts/$BUILD" \
      --service-account="$RUNTIME" --ingress=all --invoker-iam-check --no-allow-unauthenticated \
      --min=0 --max=2 --cpu=1 --memory=512Mi --timeout=35s --concurrency=4 \
      --set-env-vars="PROJECT_ID=$PROJECT_ID" 2>&1 | tee "$BASE_OUTPUT/despliegue.log"
    ;;
  invocador)
    account="${2:-$(g auth list --filter=status:ACTIVE --format="value(account)")}"
    [[ "$account" =~ ^[^[:space:]@]+@[^[:space:]@]+$ ]] || { echo "Indica un correo autorizado." >&2; exit 2; }
    [[ "$account" != *.gserviceaccount.com ]] || { echo "Usa una cuenta humana autorizada." >&2; exit 2; }
    g run services add-iam-policy-binding "$SERVICE" --region="$REGION" --member="user:$account" \
      --role=roles/run.invoker --condition=None --format="value(version)"
    echo "Rol invocador asignado al usuario autorizado."
    ;;
  acceso)
    endpoint=$(url)
    check_http no "401 403" "$endpoint/v1/salud" "$BASE_OUTPUT/sin-token.txt"
    check_http yes "200" "$endpoint/v1/salud" "$BASE_OUTPUT/salud.json"
    check_http yes "400" "$endpoint/v1/lote?desde=invalido&hasta=2026-12-17" "$BASE_OUTPUT/fecha-invalida.json"
    ;;
  lote)
    endpoint=$(url)
    check_http yes "200" "$endpoint/v1/lote?desde=2026-12-14&hasta=2026-12-17" "$BASE_OUTPUT/lote.json"
    python3 -m json.tool "$BASE_OUTPUT/lote.json"
    python3 tools/validar.py lote "$BASE_OUTPUT/lote.json"
    ;;
  publicar)
    (cd p2 && python3 demo.py "$PROJECT_ID")
    demo=$(<p2/salida/ultima_demo.txt)
    cp -- "p2/salida/$demo/publicacion.jsonl" "$BASE_OUTPUT/publicacion-$demo.jsonl"
    printf "%s\n" "$demo" > "$BASE_OUTPUT/ultima_demo.txt"
    ;;
  stream)
    demo="${2:-}"
    if [[ -z "$demo" && -s "$BASE_OUTPUT/ultima_demo.txt" ]]; then demo=$(<"$BASE_OUTPUT/ultima_demo.txt"); fi
    [[ "$demo" =~ ^E2-[0-9]{8}T[0-9]{6}-[0-9a-f]{6}$ ]] || { echo "Indica DEMO_ID o ejecuta publicar." >&2; exit 2; }
    endpoint=$(url)
    for attempt in 1 2 3 4 5 6; do
      file="$BASE_OUTPUT/stream-$demo-$attempt.json"
      check_http yes "200" "$endpoint/v1/stream?demo_id=$demo" "$file"
      if python3 tools/validar.py stream "$file"; then
        python3 -m json.tool "$file"
        cp -- "$file" "$BASE_OUTPUT/stream-conforme-$demo.json"
        exit 0
      fi
      if [[ "$attempt" != 6 ]]; then sleep 10; fi
    done
    echo "Sin conformidad tras seis consultas. Revisa Pub/Sub, Cloud Run y BigQuery." >&2
    exit 1
    ;;
  evidencias)
    zip_path="$HOME/Evidencias_P3_G03_$(date -u +%Y%m%dT%H%M%SZ).zip"
    zip -qr "$zip_path" salida-p3
    unzip -tq "$zip_path"
    printf "%s\n" "$zip_path"
    ;;
  *) echo "Uso: bash entrega3_g03.sh {verificar|permisos|desplegar|invocador [correo]|acceso|lote|publicar|stream [DEMO_ID]|evidencias}"; exit 2 ;;
esac

