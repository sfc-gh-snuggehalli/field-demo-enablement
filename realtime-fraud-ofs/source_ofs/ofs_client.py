"""
Thin client for the fraud demo's real-time path, over plain REST:

    OFS Query API   -> online features for a customer (one call per feature view, in parallel)
    Gateway         -> fraud probability / SHAP explanation from the live model version(s)
    OFS Ingest API  -> stream a transaction event into the stream feature views

Used by the simulator scripts, notebooks 04 / 05 and the in-region benchmark job; the
Command Center app (app/lib/*.ts) mirrors the same calls in TypeScript.

Endpoints and the model's input columns are resolved from Snowflake, never hardcoded:
  * OFS endpoints   SYSTEM$GET_FEATURE_STORE_ONLINE_SERVICE_STATUS (internal URL inside SPCS)
  * Gateway URL     DESC GATEWAY
  * input columns   the registered model signature (so client and model cannot drift apart)
"""
from __future__ import annotations

import json
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

import requests

sys.path.insert(0, os.path.dirname(__file__))
import demo_config as cfg  # noqa: E402

ONLINE_VIEWS = [
    (cfg.PROFILE_FV_NAME, cfg.PROFILE_FV_VER),
    (cfg.AGG_FV_NAME, cfg.AGG_FV_VER),
    (cfg.STREAM_FV_NAME, cfg.STREAM_FV_VER),
    ('TXN_STREAM_AGG', 'V1'),
]


def in_spcs() -> bool:
    return os.path.exists('/snowflake/session/token')


def decide(prob: float) -> str:
    if prob >= cfg.DECLINE_THRESHOLD:
        return 'DECLINE'
    return 'REVIEW' if prob >= cfg.REVIEW_THRESHOLD else 'APPROVE'


def _num(v, default=0.0) -> float:
    try:
        f = float(v)
    except (TypeError, ValueError):
        return float(default)
    return float(default) if f != f else f


class FraudClient:
    def __init__(self, session, internal: bool | None = None, model_version: str = 'V2',
                 token: str | None = None, gateway_url: str | None = None):
        self.session = session
        self.internal = in_spcs() if internal is None else internal
        # Inside SPCS a job can present its own mounted session token instead of a PAT.
        self.pat = token or cfg.read_pat()
        if not self.pat:
            raise RuntimeError('No PAT: set SNOWFLAKE_PAT or ~/.snowflake/fraud_ofs_pat')
        self.http = requests.Session()
        adapter = requests.adapters.HTTPAdapter(pool_connections=8, pool_maxsize=64)
        self.http.mount('https://', adapter)
        self.http.mount('http://', adapter)
        self.http.headers.update({'Authorization': f'Snowflake Token="{self.pat}"',
                                  'Content-Type': 'application/json'})
        self.query_url, self.ingest_url = self._ofs_urls()
        self.gateway_url = gateway_url or self._gateway_url()
        self.input_cols = self._input_columns(model_version)
        self.views = self._available_views()

    # ---------------------------------------------------------------- resolution
    def _ofs_urls(self):
        raw = self.session.sql(
            f"SELECT SYSTEM$GET_FEATURE_STORE_ONLINE_SERVICE_STATUS('{cfg.DATABASE}.{cfg.FEATURE_SCHEMA}')"
        ).collect()[0][0]
        eps = {e['name']: e for e in json.loads(raw).get('endpoints', [])}
        key = 'internal_url' if self.internal else 'url'
        return eps['query'][key].rstrip('/'), eps['ingest'][key].rstrip('/')

    def _gateway_url(self):
        try:
            rows = self.session.sql(f'DESC GATEWAY {cfg.DATABASE}.{cfg.ML_SCHEMA}.{cfg.GATEWAY_NAME}').collect()
        except Exception:
            return None
        for r in rows:
            url = (r.as_dict().get('ingress_url') or '').strip()
            if url and '.' in url and ' ' not in url:
                return url if url.startswith('http') else f'https://{url}'
        return None

    def _input_columns(self, version):
        try:
            from snowflake.ml.registry import Registry
            reg = Registry(session=self.session, database_name=cfg.DATABASE, schema_name=cfg.ML_SCHEMA)
            fns = {f['target_method']: f for f in reg.get_model(cfg.MODEL_NAME).version(version).show_functions()}
            return [s.name for s in fns['predict_proba']['signature'].inputs]
        except Exception:
            return list(cfg.MODEL_FEATURES)

    def _available_views(self):
        rows = self.session.sql(
            f'SHOW ONLINE FEATURE TABLES IN SCHEMA {cfg.DATABASE}.{cfg.FEATURE_SCHEMA}').collect()
        names = {r['name'].upper() for r in rows}
        return [(n, v) for n, v in ONLINE_VIEWS if any(x.startswith(f'{n}$') or x.startswith(n) for x in names)]

    # ---------------------------------------------------------------- OFS query
    def read_view(self, name, version, customer_ids):
        """Read one view for up to 10 customers. Returns ([rows], client_ms, server_ms, error)."""
        ids = [customer_ids] if isinstance(customer_ids, str) else list(customer_ids)
        t0 = time.perf_counter()
        resp = self.http.post(f'{self.query_url}/api/v1/query', timeout=10, json={
            'name': name, 'version': version, 'object_type': 'feature_view',
            'metadata_options': {'include_names': True},
            'include_diagnostics': True,
            'request_rows': [{'entity': {'CUSTOMER_ID': c}} for c in ids],
        })
        ms = (time.perf_counter() - t0) * 1000
        if resp.status_code != 200:
            return [{} for _ in ids], ms, None, f'HTTP {resp.status_code}: {resp.text[:200]}'
        body = resp.json()
        return (parse_query_response(body), ms,
                (body.get('diagnostics') or {}).get('server_time_ms'), None)

    def read_features(self, customer_id):
        """All online views in parallel for one customer.

        Returns (features, {view: client_ms}, {view: server_ms}, {view: error}).
        """
        feats, lat, server, errs = {}, {}, {}, {}
        with ThreadPoolExecutor(max_workers=len(self.views) or 1) as pool:
            futs = {pool.submit(self.read_view, n, v, customer_id): n for n, v in self.views}
            for fut, name in futs.items():
                rows, ms, srv, err = fut.result()
                lat[name], server[name] = ms, srv
                if err:
                    errs[name] = err
                feats.update({k.upper(): val for k, val in rows[0].items()})
        return feats, lat, server, errs

    def read_features_batch(self, customer_ids):
        """Features for up to 10 customers per view call. Returns ([features], client_ms)."""
        out = [dict() for _ in customer_ids]
        t0 = time.perf_counter()
        with ThreadPoolExecutor(max_workers=len(self.views) or 1) as pool:
            futs = [pool.submit(self.read_view, n, v, customer_ids) for n, v in self.views]
            for fut in futs:
                rows, _, _, _ = fut.result()
                for acc, row in zip(out, rows):
                    acc.update({k.upper(): val for k, val in row.items()})
        return out, (time.perf_counter() - t0) * 1000

    # ---------------------------------------------------------------- scoring
    def build_record(self, feats, txn):
        """Model input row: stored features + the transaction being scored."""
        ts = txn.get('TRANSACTION_TIMESTAMP') or datetime.now(timezone.utc).replace(tzinfo=None)
        request = {
            'TRANSACTION_AMOUNT': txn['TRANSACTION_AMOUNT'],
            'TRANSACTION_HOUR': txn.get('TRANSACTION_HOUR', ts.hour),
            'TRANSACTION_DAY_OF_WEEK': ts.weekday(),
            'IS_WEEKEND': int(ts.weekday() >= 5),
            'CARD_PRESENT': txn['CARD_PRESENT'],
            'IS_INTERNATIONAL': txn['IS_INTERNATIONAL'],
        }
        return {c: _num(request[c] if c in request else feats.get(c), 0.0) for c in self.input_cols}

    def score(self, records, ids=None, method='predict-proba'):
        """POST rows to the Gateway. Returns (probabilities, ms, raw_json)."""
        if not self.gateway_url:
            raise RuntimeError('Gateway URL not available yet')
        rows = [dict(r) for r in records]
        body = {'dataframe_records': rows}
        if ids:
            for r, i in zip(rows, ids):
                r['TRANSACTION_ID'] = i
            body['extra_columns'] = ['TRANSACTION_ID']
        t0 = time.perf_counter()
        resp = self.http.post(f'{self.gateway_url}/{method}', json=body, timeout=30)
        ms = (time.perf_counter() - t0) * 1000
        resp.raise_for_status()
        data = resp.json()
        if method != 'predict-proba':
            return data, ms, data
        return [fraud_probability(row) for row in data.get('data', [])], ms, data

    def explain(self, record):
        data, ms, _ = self.score([record], method='explain')
        rows = data.get('data', [])
        out = rows[0][1] if rows and isinstance(rows[0], list) else (rows[0] if rows else {})
        contrib = {}
        for k, v in (out or {}).items():
            name = k[:-len('_explanation')] if k.endswith('_explanation') else k
            contrib[name.upper()] = _num(v)
        return contrib, ms

    # ---------------------------------------------------------------- ingest
    def ingest(self, events):
        """Push ≤50 events to the stream source. Returns (accepted, ms)."""
        t0 = time.perf_counter()
        payload = [{**e, 'TRANSACTION_TIMESTAMP': _ts(e['TRANSACTION_TIMESTAMP'])} for e in events]
        resp = self.http.post(f'{self.ingest_url}/api/v1/ingest', timeout=10,
                              json={'records': {cfg.STREAM_SOURCE: payload}})
        ms = (time.perf_counter() - t0) * 1000
        if resp.status_code != 200:
            raise RuntimeError(f'Ingest HTTP {resp.status_code}: {resp.text[:300]}')
        return resp.json().get('accepted', len(events)), ms


def _ts(v):
    """Ingest timestamps must be ISO 8601; naive datetimes are treated as UTC."""
    if isinstance(v, datetime):
        return v.strftime('%Y-%m-%dT%H:%M:%SZ')
    return str(v)


def set_traffic_split(session, v1_pct: int, v2_pct: int):
    """Route Gateway traffic between the V1 and V2 services (weights must sum to 100)."""
    assert v1_pct + v2_pct == 100, 'weights must sum to 100'
    fq = f'{cfg.DATABASE}.{cfg.ML_SCHEMA}'
    session.sql(f"""
    ALTER GATEWAY {fq}.{cfg.GATEWAY_NAME}
      FROM SPECIFICATION $$
        spec:
          type: traffic_split
          split_type: custom
          targets:
            - type: endpoint
              value: {fq}.{cfg.SVC_V1}!inference
              weight: {int(v1_pct)}
            - type: endpoint
              value: {fq}.{cfg.SVC_V2}!inference
              weight: {int(v2_pct)}
      $$
    """).collect()


def get_traffic_split(session):
    """Current Gateway weights as {'V1': pct, 'V2': pct}, read back from DESC GATEWAY."""
    import re

    rows = session.sql(f'DESC GATEWAY {cfg.DATABASE}.{cfg.ML_SCHEMA}.{cfg.GATEWAY_NAME}').collect()
    spec = ' '.join(str(v) for v in rows[0].as_dict().values()) if rows else ''
    split = {'V1': 0, 'V2': 0}
    for svc, weight in re.findall(r'(\w+_V[12])!inference[\s\S]*?weight:\s*(\d+)', spec, re.I):
        split['V1' if svc.upper().endswith('V1') else 'V2'] = int(weight)
    return split


def parse_query_response(data):
    """Map positional `results[i].features` onto `metadata.features[j].name`."""
    names = [f['name'] for f in (data.get('metadata') or {}).get('features', [])]
    rows = []
    for res in data.get('results', []):
        values = res.get('features') or []
        rows.append(dict(zip(names, values)) if names else {})
    return rows or [{}]


def fraud_probability(row):
    """Gateway rows look like [index, {"output_feature_0": p0, "output_feature_1": p1}]."""
    out = row[1] if isinstance(row, list) and len(row) > 1 else row
    if isinstance(out, dict):
        for key in ('output_feature_1', 'OUTPUT_FEATURE_1', '1'):
            if key in out:
                return _num(out[key])
    return 0.0
