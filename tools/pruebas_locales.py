import datetime as dt
import decimal
import json
import sys
import unittest
from pathlib import Path
from wsgiref.validate import validator
from wsgiref.util import setup_testing_defaults

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "api"))
from app import QueryUnavailable, create_app, decimal_safe


class ApiTests(unittest.TestCase):
    def setUp(self):
        self.calls = []
        self.app = validator(create_app("lumina-demo-g03", self.fake_query))

    def fake_query(self, project, sql, params, cache):
        self.calls.append((project, sql, params, cache))
        if cache:
            return ([{"currency": "PEN", "filas_oro": 64, "operaciones": 384,
                      "monto_centimos": "5450880"}], "job-lote-local", 0)
        return ([{"mensajes_validos": 5, "claves_publicables": 2, "claves_conflictivas": 1,
                  "mensajes_invalidos": 1,
                  "ventanas": [{"district_id": "D01", "currency": "PEN", "operaciones": 2,
                                "monto_centimos": "127500", "senales_revision": 1}]}],
                "job-stream-local", 20971520)

    def request(self, route, query="", method="GET"):
        env = {}
        setup_testing_defaults(env)
        env.update(PATH_INFO=route, QUERY_STRING=query, REQUEST_METHOD=method)
        outcome = []
        data = self.app(env, lambda status, headers: outcome.extend([status, headers]))
        try:
            raw = b"".join(data)
        finally:
            data.close()
        self.assertIn(("Cache-Control", "no-store"), outcome[1])
        return int(outcome[0].split()[0]), json.loads(raw)

    def test_health(self):
        status, body = self.request("/v1/salud")
        self.assertEqual((status, body["estado"]), (200, "ok"))
        self.assertFalse(self.calls)

    def test_batch(self):
        status, body = self.request("/v1/lote", "desde=2026-12-14&hasta=2026-12-17")
        self.assertEqual((status, body["job_id"]), (200, "job-lote-local"))
        self.assertEqual(self.calls[-1][2][0], ("desde", "DATE", dt.date(2026, 12, 14)))
        self.assertIn("WHERE business_date BETWEEN @desde AND @hasta", self.calls[-1][1])

    def test_validation(self):
        for vals in ("desde=invalido&hasta=2026-12-17", "desde=2026-12-17&hasta=2026-12-14",
                     "desde=2026-12-01&hasta=2027-01-10", "desde=x&desde=y"):
            self.assertEqual(self.request("/v1/lote", vals)[0], 400)
        self.assertFalse(self.calls)

    def test_stream(self):
        status, body = self.request("/v1/stream", "demo_id=E2-20261223T052609-123dfb")
        self.assertEqual((status, body["ventanas"][0]["monto_centimos"]), (200, "127500"))
        self.assertFalse(self.calls[-1][3])
        self.assertEqual(self.calls[-1][2], [("demo", "STRING", "E2-20261223T052609-123dfb")])

    def test_bad_routes(self):
        self.assertEqual(self.request("/v1/stream", "demo_id=invalid")[0], 400)
        self.assertEqual(self.request("/missing")[0], 404)
        self.assertEqual(self.request("/v1/salud", method="POST")[0], 405)
        self.assertFalse(self.calls)

    def test_safe_conversion(self):
        self.assertEqual(decimal_safe({"val": [decimal.Decimal("123.4500")]}), {"val": ["123.4500"]})

    def test_transient_error(self):
        def unavailable(*_):
            raise QueryUnavailable

        self.app = validator(create_app("lumina-demo-g03", unavailable))
        self.assertEqual(self.request("/v1/lote", "desde=2026-12-14&hasta=2026-12-17")[0], 503)


if __name__ == "__main__":
    unittest.main()

