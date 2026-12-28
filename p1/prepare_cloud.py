import json
import sys
from pathlib import Path


def index_events(output):
    bronze = output / "bronze" / "events.ndjson"
    cloud = output / "cloud"
    cloud.mkdir(exist_ok=True)
    with bronze.open(encoding="utf-8") as lines, (cloud / "events_indexed.ndjson").open(
        "w", encoding="utf-8", newline="\n"
    ) as target:
        for position, line in enumerate(lines, 1):
            event = json.loads(line)
            event["ingest_order"] = position
            target.write(json.dumps(event, separators=(",", ":")) + "\n")


if __name__ == "__main__":
    index_events(Path(sys.argv[1] if len(sys.argv) > 1 else "salida"))

