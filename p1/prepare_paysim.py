"""Extrae una muestra reproducible de un archivo público PaySim elegido por el equipo."""
import argparse
import csv
import io
import json
import zipfile
from contextlib import contextmanager
from decimal import Decimal, InvalidOperation
from pathlib import Path


@contextmanager
def csv_source(path):
    if path.suffix.lower() == ".zip":
        with zipfile.ZipFile(path) as archive:
            candidates = [name for name in archive.namelist()
                          if name.lower().endswith(".csv") and not name.startswith("__MACOSX/")]
            if len(candidates) != 1:
                raise ValueError("El ZIP debe contener un CSV de PaySim. Si hay varios, extrae y sube el CSV elegido.")
            with archive.open(candidates[0]) as binary:
                with io.TextIOWrapper(binary, encoding="utf-8-sig", newline="") as stream:
                    yield stream, candidates[0]
    elif path.suffix.lower() == ".csv":
        with path.open(encoding="utf-8-sig", newline="") as stream:
            yield stream, path.name
    else:
        raise ValueError("Elige el ZIP descargado o el CSV de PaySim.")


def prepare(path, output):
    limit = 1_000
    kinds = {"CASH_IN", "CASH_OUT", "DEBIT", "PAYMENT", "TRANSFER"}
    records = []
    skipped_late_step = 0
    with csv_source(path) as (stream, member):
        reader = csv.DictReader(stream)
        fields = {"step", "type", "amount", "isFraud"}
        if not fields.issubset(reader.fieldnames or []):
            raise ValueError("Faltan columnas requeridas: step, type, amount o isFraud. Revisa el archivo de origen.")
        for row_number, row in enumerate(reader, start=1):
            try:
                step = int(row["step"])
                if step < 1:
                    raise ValueError
                if step > 96:
                    skipped_late_step += 1
                    continue
                kind = row["type"]
                amount = Decimal(row["amount"])
                fraud = int(row["isFraud"])
                if kind not in kinds or not amount.is_finite() or amount < 0 or fraud not in {0, 1}:
                    raise ValueError
            except (InvalidOperation, TypeError, ValueError) as exc:
                raise ValueError(f"Registro no interpretable en la fila de datos {row_number}.") from exc
            records.append((f"PAYSIM-{row_number}", row_number, step, kind, format(amount, "f"), fraud))
            if len(records) == limit:
                break
    if not records:
        raise ValueError("No se encontraron registros en las primeras 96 horas simuladas.")
    output.mkdir(parents=True, exist_ok=True)
    with (output / "paysim_sample.csv").open("w", encoding="utf-8", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(["event_id", "source_row", "step_hour", "operation", "amount_simulated", "fraud_label"])
        writer.writerows(records)
    summary = {
        "archivo_seleccionado": path.name,
        "csv_interno": member,
        "ventana_step": [1, 96],
        "limite_filas": limit,
        "filas_extraidas": len(records),
        "step_minimo": min(row[2] for row in records),
        "step_maximo": max(row[2] for row in records),
        "etiquetas_fraude_positivas": sum(row[5] for row in records),
        "filas_excluidas_por_step": skipped_late_step,
    }
    data = json.dumps(summary, ensure_ascii=False, indent=2) + "\n"
    (output / "paysim_manifest.json").write_text(data, encoding="utf-8")
    print(data, end="")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--out", type=Path, default=Path("salida/paysim"))
    args = parser.parse_args()
    try:
        prepare(args.source, args.out)
    except (OSError, ValueError, zipfile.BadZipFile) as exc:
        parser.exit(1, f"PaySim: {exc}\n")
