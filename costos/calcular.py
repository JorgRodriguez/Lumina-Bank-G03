import json
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path

path = Path(__file__).with_name("supuestos.json")
config = json.loads(path.read_text(encoding="utf-8"), parse_float=Decimal)
rate, hours, months = config["tarifas"], config["horas_mes"], config["meses"]


def price(s):
    run_rate = rate["run_vcpu_s"] + Decimal(".5") * rate["run_gib_s"]
    base = {
        "Pub/Sub": Decimal(s["pub_gib"]) / 1024 * rate["pub_usd_tib"],
        "Dataflow": s["flow_dcu"] * rate["dataflow_dcu"],
        "Cloud Run de riesgo": s["riesgo_activo_s"] * run_rate
        + s["riesgo_ocioso_h"] * 3600 * rate["run_riesgo_ocioso_s"]
        + Decimal(s["operaciones"]) / 1000000 * rate["run_millon"],
        "Valkey": s["valkey_nodos"] * hours * rate["valkey_nodo_h"],
        "BigQuery interno": s["bq_interno_tib"] * rate["bq_query_tib"]
        + s["bq_gib_mes"] * rate["bq_gib_mes"] + s["bq_ingesta_gib"] * rate["bq_ingesta_gib"],
        "Cloud Storage": s["gcs_gib_mes"] * rate["gcs_gib_mes"] + s["gcs_turbo_gib"] * rate["gcs_turbo_gib"],
        "Cloud Logging": s["log_gib"] * rate["log_gib"],
        "Red y servicios auxiliares": s["red_reserva_usd"],
        "Cloud Composer": s["composer_dcu"] * hours * rate["composer_dcu_h"]
        + s["composer_bd_gib"] * hours * rate["composer_bd_gib_h"],
        "Dataplex": s["dataplex_dcu_h"] * rate["dataplex_dcu_h"],
    }
    delta = {
        "API Cloud Run": s["api_solicitudes"] * s["api_tiempo_s"]
        * (s["api_vcpu"] * rate["run_vcpu_s"] + s["api_gib"] * rate["run_gib_s"])
        + Decimal(s["api_solicitudes"]) / 1000000 * rate["run_millon"],
        "Lecturas BigQuery de API": s["api_bq_tib"] * rate["bq_query_tib"],
    }
    return base, delta


def usd(amount):
    return f'{Decimal(amount).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP):,.2f}'


if __name__ == "__main__":
    for name, s in config["escenarios"].items():
        base, delta = price(s)
        subtotal, incremental = sum(base.values()), sum(delta.values())
        result = subtotal + incremental
        print(f"\n{name} | USD por mes")
        for label, amount in {**base, **delta}.items():
            print(f"  {label:<27} {usd(amount):>10}")
        print(f"  Subtotal heredado de P1    {usd(subtotal):>10}")
        print(f"  Incremento exposición     {usd(incremental):>10}")
        print(f"  Total mensual              {usd(result):>10}")
        print(f"  Año 1 ({months} meses)           {usd(result * months):>10}")
        if s["operaciones"] > 0:
            print(f"  USD por millón de op.      {usd(result * 1000000 / s['operaciones']):>10}")

