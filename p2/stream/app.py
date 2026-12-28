import json
import os
from datetime import datetime, timezone

from flask import Flask, request
from google.cloud import bigquery

from procesar import transformar


project = os.environ['PROJECT_ID']
subscription = f'projects/{project}/subscriptions/lumina-e2-push'
bq = bigquery.Client(project=project, location='US')
app = Flask(__name__)
app.config['MAX_CONTENT_LENGTH'] = 256 * 1024


@app.post('/')
def push():
    now = datetime.now(timezone.utc)
    envelope = request.get_json(silent=True)
    if not isinstance(envelope, dict) or envelope.get('subscription') != subscription:
        return ('Suscripcion invalida', 400)
    if not isinstance(envelope.get('message'), dict):
        return ('Mensaje invalido', 400)
    try:
        target, row = transformar(envelope['message'], now)
    except ValueError:
        return ('Sobre invalido', 400)

    try:
        errors = bq.insert_rows_json(
            f'{project}.lumina_p2_stream.{target}', [row], row_ids=[row['message_id']], timeout=8,
        )
    except Exception as exc:
        print(json.dumps({'severity': 'ERROR', 'result': 'bq_retry', 'error_type': type(exc).__name__}), flush=True)
        return ('Reintentar', 503)
    if errors:
        print(json.dumps({'severity': 'ERROR', 'result': 'bq_insert_rejected',
                          'message_id': row['message_id']}), flush=True)
        return ('Reintentar', 503)

    print(json.dumps({'severity': 'INFO', 'result': target, 'message_id': row['message_id'],
                      'demo_id': row.get('demo_id'), 'event_id': row.get('event_id'),
                      'processed_at': row['processed_at']}), flush=True)
    return ('', 204)
