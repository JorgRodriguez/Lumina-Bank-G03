"""Demostrador de Entrega 1. Sólo datos sintéticos, Python 3.10+."""
import argparse
import csv
import hashlib
import json
import re
import sqlite3
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

DATES = tuple(date(2026, 12, 14) + timedelta(days=i) for i in range(4))
ENTITIES = tuple(f"E{i:02}" for i in range(1, 13))
DISTRICTS = tuple(f"D{i:02}" for i in range(1, 9))
CURRENCIES = ("USD", "PEN")
FIELDS = ("event_id", "event_time", "entity_id", "district_id", "account_token",
          "operation", "currency", "amount_cents", "schema_version")
GRAIN = ("business_date", "entity_id", "currency")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_json(path, data):
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def write_csv(path, names, rows):
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f, lineterminator="\n")
        writer.writerow(names)
        writer.writerows(rows)


def read_csv(path):
    with path.open(newline="", encoding="utf-8-sig") as f:
        return list(csv.DictReader(f))


def generate(bronze):
    events = []
    for day_idx, when in enumerate(DATES):
        for entity_idx, entity in enumerate(ENTITIES, 1):
            for district_idx, district in enumerate(DISTRICTS, 1):
                for currency_idx, currency in enumerate(CURRENCIES):
                    key = f"{day_idx}-{entity}-{district}-{currency}"
                    events.append({
                        "event_id": f"EV-{key}",
                        "event_time": f"{when.isoformat()}T{8+currency_idx:02}:00:{district_idx:02}Z",
                        "entity_id": entity, "district_id": district,
                        "account_token": f"SIM-{entity}-{district}",
                        "operation": "CASH_OUT" if (entity_idx + district_idx) % 2 else "TRANSFER",
                        "currency": currency, "amount_cents": 10_000 + 100*day_idx + 600*entity_idx
                        + 30*district_idx + 10*currency_idx, "schema_version": 1,
                    })

    replay = [dict(e) for e in events[::32]]
    invalid = [
        dict(events[0], event_id="EV-BAD-AMOUNT", amount_cents=-100),
        dict(events[1], event_id="EV-BAD-DISTRICT", district_id="D99"),
        dict(events[2], event_id="EV-BAD-VERSION", schema_version=9),
        dict(events[3], amount_cents=events[3]["amount_cents"] + 1),
    ]
    with (bronze / "events.ndjson").open("w", encoding="utf-8", newline="\n") as f:
        for event in events + replay + invalid:
            f.write(json.dumps(event, separators=(",", ":")) + "\n")

    write_csv(bronze / "districts.csv", ["district_id", "region_code"],
              [(d, "DL-SIM") for d in DISTRICTS])
    write_csv(bronze / "context_daily.csv",
              ["business_date", "district_id", "holiday_flag", "daily_context_index"],
              [(day, d, int(day_index == 2 and district_index % 2 == 0), 60 + day_index + district_index)
               for day_index, day in enumerate(DATES) for district_index, d in enumerate(DISTRICTS, 1)])
    # Expected control totals come from the closed-form fixture specification:
    # eight district amounts with a fixed intercept and 30 * (1 + ... + 8).
    write_csv(bronze / "closures.csv", list(GRAIN) + ["n", "amount_cents"],
              [(day, entity, currency, 8, 8 * (10_000 + 100*i + 600*j + 10*k) + 1080)
               for i, day in enumerate(DATES) for j, entity in enumerate(ENTITIES, 1)
               for k, currency in enumerate(CURRENCIES)])

    manifest = {
        "scenario": "lumina-synthetic-v1", "data_origin": "SIMULACION_PROPIA",
        "catalogue": {
            "events.ndjson": {"producer": "núcleo simulado", "grain": "evento", "records": len(events + replay + invalid)},
            "closures.csv": {"producer": "contabilidad simulada", "grain": "fecha/entidad/moneda", "records": 96},
            "districts.csv": {"producer": "datos maestros simulados", "grain": "distrito", "records": 8},
            "context_daily.csv": {"producer": "contexto simulado", "grain": "fecha/distrito", "records": 32},
        },
    }
    for filename, metadata in manifest["catalogue"].items():
        metadata["sha256"] = digest(bronze / filename)
    write_json(bronze / "manifest.json", manifest)
    return manifest


def key_exists_once(rows, fields):
    keys = {tuple(row[field] for field in fields) for row in rows}
    if len(keys) != len(rows):
        raise ValueError(f"Clave duplicada: {fields}")


def validate(event, districts):
    if set(event) != set(FIELDS):
        return "schema_fields"
    if event["schema_version"] != 1:
        return "schema_version"
    for field in FIELDS:
        if field not in ("schema_version", "amount_cents") and not isinstance(event[field], str):
            return "data_type"
    if not re.fullmatch(r"EV-[A-Za-z0-9-]+", event["event_id"]):
        return "event_id"
    if not re.fullmatch(r"SIM-E[0-9]{2}-D[0-9]{2}", event["account_token"]):
        return "account_token"
    if event["entity_id"] not in ENTITIES or event["district_id"] not in districts:
        return "dim_reference"
    if event["currency"] not in CURRENCIES or event["operation"] not in ("CASH_OUT", "TRANSFER"):
        return "domain"
    if type(event["amount_cents"]) is not int or event["amount_cents"] <= 0:
        return "amount_cents"
    try:
        event_time = datetime.fromisoformat(event["event_time"].replace("Z", "+00:00"))
    except ValueError:
        return "event_time"
    if event_time.utcoffset() != timedelta(0):
        return "event_time_utc"
    return None


def prepare_events(bronze, silver):
    districts = read_csv(bronze / "districts.csv")
    key_exists_once(districts, ["district_id"])
    district_ids = {d["district_id"] for d in districts}
    accepted = {}
    rejects = []
    duplicates = 0
    with (bronze / "events.ndjson").open(encoding="utf-8") as f:
        for line_number, line in enumerate(f, 1):
            event = json.loads(line)
            reason = validate(event, district_ids)
            key = (event["entity_id"], event["event_id"])
            if reason is None and key in accepted:
                if event == accepted[key]:
                    duplicates += 1
                    continue
                reason = "same_id_different_payload"
            if reason:
                rejects.append((line_number, event["event_id"], reason))
            else:
                accepted[key] = event
    write_csv(silver / "quarantine.csv", ["bronze_line", "event_id", "reason"], rejects)
    write_csv(silver / "events.csv", FIELDS,
              [tuple(e[field] for field in FIELDS) for e in accepted.values()])
    with (silver / "publish_sample.ndjson").open("w", encoding="utf-8", newline="\n") as f:
        for e in list(accepted.values())[:12]:
            f.write(json.dumps(e, separators=(",", ":")) + "\n")
    return list(accepted.values()), duplicates, rejects


def transform(bronze, silver, gold, events):
    context = read_csv(bronze / "context_daily.csv")
    closures = read_csv(bronze / "closures.csv")
    key_exists_once(context, ["business_date", "district_id"])
    key_exists_once(closures, GRAIN)

    with sqlite3.connect(":memory:") as conn:
        conn.executescript("""
        CREATE TABLE event (business_date TEXT, event_id TEXT, entity_id TEXT, district_id TEXT,
                            currency TEXT, amount_cents INTEGER, PRIMARY KEY (entity_id,event_id));
        CREATE TABLE context (business_date TEXT, district_id TEXT, holiday_flag INTEGER,
                              index_value INTEGER, PRIMARY KEY (business_date,district_id));
        CREATE TABLE closure (business_date TEXT, entity_id TEXT, currency TEXT,
                              n INTEGER, amount_cents INTEGER,
                              PRIMARY KEY (business_date,entity_id,currency));
        """)
        conn.executemany("INSERT INTO event VALUES (?,?,?,?,?,?)",
                         [(e["event_time"][:10], e["event_id"], e["entity_id"], e["district_id"],
                           e["currency"], e["amount_cents"]) for e in events])
        conn.executemany("INSERT INTO context VALUES (?,?,?,?)",
                         [(r["business_date"], r["district_id"], int(r["holiday_flag"]),
                           int(r["daily_context_index"])) for r in context])
        conn.executemany("INSERT INTO closure VALUES (?,?,?,?,?)",
                         [(r["business_date"], r["entity_id"], r["currency"], int(r["n"]),
                           int(r["amount_cents"])) for r in closures])
        controls = conn.execute("""
        WITH actual AS (
          SELECT business_date,entity_id,currency,COUNT(*) n,SUM(amount_cents) amount_cents
          FROM event GROUP BY business_date,entity_id,currency
        ), keys AS (
          SELECT business_date,entity_id,currency FROM closure
          UNION SELECT business_date,entity_id,currency FROM actual
        )
        SELECT k.business_date,k.entity_id,k.currency,c.n,a.n,c.amount_cents,a.amount_cents,
               CASE WHEN c.n=a.n AND c.amount_cents=a.amount_cents THEN 'OK' ELSE 'ERROR' END
        FROM keys k LEFT JOIN closure c USING (business_date,entity_id,currency)
        LEFT JOIN actual a USING (business_date,entity_id,currency)
        ORDER BY 1,2,3
        """).fetchall()
        aggregated = conn.execute("""
        WITH totals AS (
          SELECT business_date,district_id,currency,COUNT(*) n,SUM(amount_cents) amount_cents
          FROM event GROUP BY business_date,district_id,currency
        )
        SELECT t.business_date,t.district_id,t.currency,t.n,t.amount_cents,c.holiday_flag,c.index_value
        FROM totals t LEFT JOIN context c USING (business_date,district_id)
        ORDER BY 1,2,3
        """).fetchall()
    write_csv(silver / "reconciliation.csv", list(GRAIN) +
              ["expected_n", "loaded_n", "expected_cents", "loaded_cents", "status"], controls)
    write_csv(gold / "operations_daily.csv",
              ["business_date", "district_id", "currency", "n", "amount_cents",
               "holiday_flag", "daily_context_index"], aggregated)
    return controls, aggregated


def run(output):
    # Output is a fresh or explicitly selected directory for reproducible fixtures.
    paths = [output / zone for zone in ("bronze", "silver", "gold")]
    for p in paths:
        p.mkdir(parents=True, exist_ok=True)
    bronze, silver, gold = paths
    manifest = generate(bronze)
    events, duplicates, rejects = prepare_events(bronze, silver)
    controls, rows = transform(bronze, silver, gold, events)
    registry = {
        "manifest_hash_ok": all(digest(bronze / filename) == m["sha256"]
                                for filename, m in manifest["catalogue"].items()),
        "partition_groups_reconciled": len(controls) == 96 and all(r[-1] == "OK" for r in controls),
        "complete_context": len(rows) == 64 and all(r[-2] is not None for r in rows),
        "count_conserved": sum(r[3] for r in rows) == len(events),
        "amount_conserved_by_currency": all(
            sum(r[4] for r in rows if r[2] == currency)
            == sum(e["amount_cents"] for e in events if e["currency"] == currency)
            for currency in CURRENCIES),
        "no_token_in_gold": "account_token" not in (gold / "operations_daily.csv").read_text(encoding="utf-8").splitlines()[0],
        "fixture_cases_detected": duplicates == 24 and [r[2] for r in rejects] == [
            "amount_cents", "dim_reference", "schema_version", "same_id_different_payload"],
        "rows_accounted": len(events) + duplicates + len(rejects)
        == manifest["catalogue"]["events.ndjson"]["records"],
    }
    result = {
        "environment": "LOCAL_SQLITE", "data_origin": manifest["data_origin"],
        "executed_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "bronze_events": manifest["catalogue"]["events.ndjson"]["records"],
        "silver_events": len(events), "discarded_identical_replays": duplicates,
        "quarantined": len(rejects), "reconciled_groups": sum(r[-1] == "OK" for r in controls),
        "gold_rows": len(rows), "checks": registry,
        "verified_processing": ["T1", "T2", "T3", "T4"],
        "gold_sha256": digest(gold / "operations_daily.csv"),
    }
    write_json(output / "evidence_local.json", result)
    print(json.dumps(result, indent=2, ensure_ascii=False))
    if not all(registry.values()):
        raise SystemExit(1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path("salida_local"))
    run(parser.parse_args().out)

