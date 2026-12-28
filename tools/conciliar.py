"""Cruza los mensajes publicados, la respuesta de la API y el registro HTTP."""
import json
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "p2"))
from demo import cases
from datetime import datetime, timezone


def require(condition, detail):
    if not condition:
        raise SystemExit(detail)


data = root / "muestras"
result, = data.glob("stream-conforme-*.json")
response = json.loads(result.read_text())
demo = response["demo_id"]
entries = (data / f"publicacion-{demo}.jsonl").read_text().splitlines()
events = [json.loads(x) for x in entries]
expected = cases(demo, datetime.now(timezone.utc))
pairs = [(x["caso"], x["event_id"]) for x in events]
require(pairs == [(case, event["event_id"]) for case, event in expected], "Revisar eventos")
ids = [x for e in events for x in e["message_ids"]]
require(len(ids) == len(set(ids)) == 6, "Revisar mensajes de Pub/Sub")
http = (data / "http.txt").read_text().splitlines()
codes = [int(x.split("HTTP ")[1].split()[0]) for x in http]
require(codes[-6:] == [403, 200, 400, 200, 200, 200], "Revisar orden HTTP de P3")
require(demo in http[-1], "La consulta corresponde a otra demostración")
print("Publicaciones y registro HTTP conformes:", demo)
