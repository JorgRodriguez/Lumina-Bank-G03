import json
import sys
from pathlib import Path

mode, file = sys.argv[1:]
record = json.loads(Path(file).read_text(encoding="utf-8"))
if mode == "lote":
    values = {row["currency"]: (row["filas_oro"], row["operaciones"], int(row["monto_centimos"]))
              for row in record["por_moneda"]}
    expected = {"PEN": (64, 384, 5450880), "USD": (64, 384, 5447040)}
    if values != expected:
        sys.exit(f"Resultado distinto del lote de referencia de P2: {values}")
elif mode == "stream":
    counts = tuple(record[k] for k in
                   ("mensajes_validos", "claves_publicables", "claves_conflictivas", "mensajes_invalidos"))
    windows = record["ventanas"]
    if not (counts == (5, 2, 1, 1) and len(windows) == 1):
        sys.exit(f"Flujo todavía distinto del patrón esperado. Conteos={counts}, ventanas={len(windows)}")
    row = windows[0]
    actual = (row["district_id"], row["currency"], row["operaciones"],
              int(row["monto_centimos"]), row["senales_revision"])
    if actual != ("D01", "PEN", 2, 127500, 1):
        sys.exit(f"Agregado distinto del patrón esperado: {actual}")
else:
    sys.exit("Usa lote o stream.")
if not record.get("job_id"):
    sys.exit("La respuesta no incluye Job ID.")
print(f"Conforme {mode}. Job ID: {record['job_id']}")

