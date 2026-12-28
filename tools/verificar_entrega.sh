#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
for script in entrega3.sh entrega3_g03.sh p1/cloud_lab.sh p2/entrega2.sh; do
  bash -n "$script"
done
python3 tools/pruebas_locales.py
python3 tools/validar.py lote muestras/lote.json
python3 tools/validar.py stream muestras/stream-conforme-*.json
python3 tools/conciliar.py
python3 costos/calcular.py
