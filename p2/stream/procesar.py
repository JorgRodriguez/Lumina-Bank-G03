import base64
import binascii
import json
import re
from datetime import datetime, timezone


RULE_VERSION = 'p2-v1'
DEMO_ID = re.compile(r'E2-[0-9]{8}T[0-9]{6}-[0-9a-f]{6}')
THRESHOLDS = {'PEN': 100000, 'USD': 30000}


class Rechazo(ValueError):
    pass


def utc_datetime(value):
    if not isinstance(value, str):
        raise ValueError('Se requiere fecha ISO 8601 con zona')
    result = datetime.fromisoformat(value.replace('Z', '+00:00'))
    if result.tzinfo is None:
        raise ValueError('Se requiere zona horaria')
    return result.astimezone(timezone.utc)


def validar(event, published_at):
    demo_id = event.get('demo_id')
    if not isinstance(demo_id, str) or not DEMO_ID.fullmatch(demo_id):
        raise Rechazo('DEMO_INVALIDA')
    if type(event.get('schema_version')) is not int or event['schema_version'] != 1:
        raise Rechazo('VERSION_INVALIDA')
    event_id = event.get('event_id')
    if not isinstance(event_id, str) or not re.fullmatch(re.escape(demo_id) + r'-[0-9]{2}', event_id):
        raise Rechazo('ID_INVALIDO')
    if event.get('entity_id') not in tuple(f'E{i:02}' for i in range(1, 13)):
        raise Rechazo('ENTIDAD_INVALIDA')
    if event.get('district_id') not in tuple(f'D{i:02}' for i in range(1, 9)):
        raise Rechazo('DISTRITO_INVALIDO')
    if event.get('operation') not in ('CASH_OUT', 'TRANSFER'):
        raise Rechazo('OPERACION_INVALIDA')
    if event.get('currency') not in tuple(THRESHOLDS):
        raise Rechazo('MONEDA_INVALIDA')
    amount = event.get('amount_cents')
    if type(amount) is not int or not 0 < amount <= 100_000_000_000:
        raise Rechazo('MONTO_INVALIDO')
    try:
        event_time = utc_datetime(event.get('event_time'))
    except ValueError as exc:
        raise Rechazo('HORA_INVALIDA') from exc
    lag = (published_at - event_time).total_seconds()
    if not -60 <= lag <= 600:
        raise Rechazo('EVENTO_FUERA_DE_VENTANA')
    return event_time


def transformar(message, now):
    message_id = message.get('messageId') or message.get('message_id')
    if not isinstance(message_id, str) or not message_id.isdigit():
        raise ValueError('Sobre de Pub/Sub sin ID valido')
    control = {'message_id': message_id, 'processed_at': now.timestamp()}
    event = {}
    try:
        payload = json.loads(base64.b64decode(message.get('data', ''), validate=True))
        if not isinstance(payload, dict):
            raise Rechazo('JSON_INVALIDO')
        event = payload
        published_at = utc_datetime(message.get('publishTime') or message.get('publish_time'))
        event_time = validar(event, published_at)
    except Rechazo as exc:
        return 'cuarentena', {
            **control,
            'demo_id': event['demo_id'] if isinstance(event.get('demo_id'), str) and DEMO_ID.fullmatch(event['demo_id']) else None,
            'event_id': event['event_id'] if isinstance(event.get('event_id'), str) and re.fullmatch(DEMO_ID.pattern + r'-[0-9]{2}', event['event_id']) else None,
            'reject_reason': str(exc),
        }
    except (ValueError, TypeError, binascii.Error, RecursionError):
        return 'cuarentena', {**control, 'reject_reason': 'JSON_O_FECHA_PUBLICACION_INVALIDA'}

    fields = ('demo_id', 'event_id', 'entity_id', 'district_id', 'operation', 'currency', 'amount_cents')
    row = {field: event[field] for field in fields}
    risk = event['operation'] == 'CASH_OUT' and event['amount_cents'] >= THRESHOLDS[event['currency']]
    window = event_time.replace(minute=event_time.minute // 5 * 5, second=0, microsecond=0)
    return 'eventos_validos', {
        **row, **control, 'publish_time': published_at.timestamp(), 'event_time': event_time.timestamp(),
        'window_start': window.timestamp(), 'risk_signal': 'REVISAR_RETIRO_ALTO' if risk else 'SIN_ALERTA',
        'rule_version': RULE_VERSION,
    }
