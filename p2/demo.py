import argparse
import json
import re
import secrets
from datetime import datetime, timezone
from pathlib import Path
from subprocess import CalledProcessError, run


def cases(demo_id, now):
    sample = {
        'demo_id': demo_id, 'entity_id': 'E01', 'district_id': 'D01',
        'currency': 'PEN', 'operation': 'CASH_OUT', 'event_time': now.isoformat(),
        'schema_version': 1,
    }
    first = {**sample, 'event_id': f'{demo_id}-01', 'amount_cents': 125000}
    second = {**sample, 'event_id': f'{demo_id}-02', 'amount_cents': 2500, 'operation': 'TRANSFER'}
    conflict = {**sample, 'event_id': f'{demo_id}-03', 'amount_cents': 10000}
    invalid = {**sample, 'event_id': f'{demo_id}-04', 'amount_cents': -1}
    return [('valido_alto', first), ('duplicado', first), ('valido_bajo', second),
            ('conflicto_a', conflict), ('conflicto_b', {**conflict, 'amount_cents': 20000}),
            ('invalido', invalid)]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('project_id')
    args = parser.parse_args()
    if not re.fullmatch(r'[a-z][a-z0-9-]{4,28}[a-z0-9]', args.project_id):
        parser.error('ID tecnico de proyecto no valido')
    now = datetime.now(timezone.utc).replace(microsecond=0)
    demo_id = f'E2-{now:%Y%m%dT%H%M%S}-{secrets.token_hex(3)}'
    folder = Path('salida') / demo_id
    folder.mkdir(parents=True)
    print(f'DEMO_ID={demo_id}', flush=True)
    out = folder / 'publicacion.jsonl'
    with out.open('w', encoding='utf-8') as log:
        for name, event in cases(demo_id, now):
            try:
                published = run(['gcloud', 'pubsub', 'topics', 'publish', 'lumina-e2-transacciones',
                                 f'--project={args.project_id}', '--format=json',
                                 '--message=' + json.dumps(event, separators=(',', ':'))],
                                check=True, text=True, capture_output=True, encoding='utf-8')
            except CalledProcessError as exc:
                raise SystemExit(f'Publicacion incompleta ({name}): {exc.stderr.strip()}') from exc
            record = {'caso': name, 'event_id': event['event_id'],
                      'message_ids': json.loads(published.stdout)['messageIds']}
            line = json.dumps(record, ensure_ascii=False)
            log.write(line + '\n')
            log.flush()
            print(line, flush=True)
    Path('salida/ultima_demo.txt').write_text(demo_id + '\n', encoding='utf-8')
    print(f'Evidencia: {out}', flush=True)


if __name__ == '__main__':
    main()
