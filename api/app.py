import datetime as dt
import decimal
import json
import logging
import os
import re
from functools import lru_cache
from urllib.parse import parse_qs

import queries

LOG = logging.getLogger(__name__)
PROJECT_ID_RE = re.compile(r"[a-z][a-z0-9-]{4,28}[a-z0-9]")
DATE_RE = re.compile(r"\d{4}-\d{2}-\d{2}")
DEMO_RE = re.compile(r"E2-\d{8}T\d{6}-[0-9a-f]{6}")
MAX_BYTES = 1_073_741_824


class QueryUnavailable(Exception):
    pass


@lru_cache(maxsize=1)
def get_client(project):
    from google.cloud import bigquery

    return bigquery.Client(project=project, location="US")


def prepare_batch(args):
    first, last = args.get("desde", ""), args.get("hasta", "")
    if not DATE_RE.fullmatch(first) or not DATE_RE.fullmatch(last):
        raise ValueError("Envía desde y hasta en formato AAAA-MM-DD.")
    start, end = dt.date.fromisoformat(first), dt.date.fromisoformat(last)
    if not 0 <= (end - start).days <= 30:
        raise ValueError("El rango debe ser ascendente y tener hasta 31 días.")
    return start, end


def decimal_safe(value):
    if isinstance(value, decimal.Decimal):
        return format(value, "f")
    if isinstance(value, (dt.date, dt.datetime)):
        return value.isoformat()
    if isinstance(value, list):
        return [decimal_safe(item) for item in value]
    if hasattr(value, "items"):
        return {key: decimal_safe(item) for key, item in value.items()}
    return value


def run_query(project, sql, parameters, cache):
    from google.api_core.exceptions import GoogleAPICallError
    from google.cloud import bigquery

    cfg = bigquery.QueryJobConfig(
        query_parameters=[bigquery.ScalarQueryParameter(*p) for p in parameters],
        maximum_bytes_billed=MAX_BYTES, use_query_cache=cache, job_timeout_ms=20000,
        labels={"entrega": "p3", "aplicacion": "lumina"},
    )
    try:
        job = get_client(project).query(sql, location="US", job_config=cfg, timeout=8)
        rows = [decimal_safe(row) for row in job.result(timeout=22)]
    except (GoogleAPICallError, TimeoutError) as exc:
        LOG.warning("Consulta BigQuery falló: %s", type(exc).__name__)
        raise QueryUnavailable from exc
    return rows, job.job_id, job.total_bytes_billed


def handle(env, project, query_runner):
    if env["REQUEST_METHOD"] != "GET":
        return "405 Method Not Allowed", {"error": "Usa GET."}
    route = env["PATH_INFO"]
    if route == "/v1/salud":
        return "200 OK", {"servicio": "lumina-e3-consulta", "estado": "ok"}
    if route not in ("/v1/lote", "/v1/stream"):
        return "404 Not Found", {"error": "Ruta desconocida."}
    try:
        values = parse_qs(env.get("QUERY_STRING", ""), keep_blank_values=True, max_num_fields=10)
        if any(len(items) != 1 for items in values.values()):
            raise ValueError("Envía cada parámetro una sola vez.")
        args = {key: items[0] for key, items in values.items()}
        if route == "/v1/lote":
            start, end = prepare_batch(args)
            params = [("desde", "DATE", start), ("hasta", "DATE", end)]
            rows, job, size = query_runner(project, queries.batch(project), params, True)
            result = {"desde": start.isoformat(), "hasta": end.isoformat(), "por_moneda": rows}
        else:
            demo = args.get("demo_id", "")
            if not DEMO_RE.fullmatch(demo):
                raise ValueError("Envía un demo_id completo generado por P2.")
            rows, job, size = query_runner(project, queries.stream(project), [("demo", "STRING", demo)], False)
            result = {"demo_id": demo, **rows[0]}
    except ValueError as exc:
        return "400 Bad Request", {"error": str(exc)}
    except QueryUnavailable:
        return "503 Service Unavailable", {"error": "Consulta temporalmente no disponible. Revisa los registros del servicio."}
    return "200 OK", {**result, "job_id": job, "bytes_facturados": size}


def create_app(project=None, query_runner=run_query):
    project = project or os.environ["PROJECT_ID"]
    if not PROJECT_ID_RE.fullmatch(project):
        raise ValueError("PROJECT_ID inválido.")

    def application(env, start_response):
        status, value = handle(env, project, query_runner)
        body = json.dumps(value, ensure_ascii=False).encode("utf-8")
        headers = [("Content-Type", "application/json; charset=utf-8"),
                   ("Content-Length", str(len(body))), ("Cache-Control", "no-store")]
        if status.startswith("405"):
            headers.append(("Allow", "GET"))
        start_response(status, headers)
        return [body]

    return application

