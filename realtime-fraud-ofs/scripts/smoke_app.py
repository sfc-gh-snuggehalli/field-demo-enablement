"""
Headless smoke test of the Fraud Command Center app (./demo.sh smoke).

Starts `next dev` on its own port (or uses --url), then calls every API route the views use
against the live demo objects and prints one PASS / FAIL line per check. Exits 1 on any FAIL.
The score check streams one event in (ingest), so it also proves the write path.

    uv run python scripts/smoke_app.py               # start the app, check, stop it
    uv run python scripts/smoke_app.py --url http://localhost:3417
"""
import argparse
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import requests

HERE = Path(__file__).resolve().parent.parent
RESULTS = []
HEADERS = {}


def report(name, ok, evidence):
    RESULTS.append(ok)
    print(f"{'PASS' if ok else 'FAIL'} | {name} | {evidence}", flush=True)


def call(base, method, path, body=None, timeout=180):
    t0 = time.time()
    r = requests.request(method, base + path, json=body, headers=HEADERS, timeout=timeout)
    ms = (time.time() - t0) * 1000
    try:
        data = r.json()
    except ValueError:
        data = {'error': r.text[:200]}
    return r.status_code, data, ms


def start_app(port):
    log = open(HERE / '.logs' / 'app-smoke.log', 'w')
    proc = subprocess.Popen(['npm', 'run', 'dev', '--', '--port', str(port)], cwd=HERE / 'app',
                            stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
    base = f'http://localhost:{port}'
    for _ in range(90):
        if proc.poll() is not None:
            sys.exit(f'The app exited early; see .logs/app-smoke.log')
        try:
            if requests.get(base + '/status', timeout=5).ok:
                return proc, base
        except requests.RequestException:
            pass
        time.sleep(2)
    os.killpg(proc.pid, signal.SIGTERM)
    sys.exit('The app did not answer /status within 3 minutes; see .logs/app-smoke.log')


def run_checks(base):
    code, d, ms = call(base, 'GET', '/api/overview')
    online = (d.get('onlineService') or {}).get('status')
    services = {s['name']: s['status'] for s in d.get('services', [])}
    versions = [v.get('version') or v.get('name') for v in d.get('versions', [])]
    report('overview', code == 200 and online == 'RUNNING' and len(services) == 2
           and all(s == 'RUNNING' for s in services.values()) and len(d.get('onlineViews', [])) == 4,
           f"online service {online}, services {services}, versions {versions}, "
           f"{len(d.get('onlineViews', []))} online views, {d.get('modelInputs')} model inputs, "
           f"split {(d.get('gateway') or {}).get('split')}")

    code, d, ms = call(base, 'GET', '/api/customers')
    customers = d.get('customers', [])
    report('customers', code == 200 and len(customers) > 0,
           f"{len(customers)} preset customers ({sum(1 for c in customers if c.get('risky'))} risky)")
    if not customers:
        return
    risky = next((c for c in customers if c.get('risky')), customers[0])

    txn = {'amount': 4999.99, 'hour': 3, 'cardPresent': False, 'international': True}
    code, d, ms = call(base, 'POST', '/api/score',
                       {'customerId': risky['id'], 'txn': txn, 'ingest': True})
    views = d.get('views', [])
    errors = [v['view'] for v in views if v.get('error')]
    t = d.get('timings', {})
    report('score + ingest', code == 200 and isinstance(d.get('prob'), (int, float)) and not errors
           and t.get('ingestMs') is not None,
           f"{risky['id']}: prob {d.get('prob', 0):.3f} -> {d.get('decision')}, {len(views)} views"
           + (f' (errors {errors})' if errors else '')
           + f", features {t.get('featuresMs', 0):.0f} ms, model {t.get('scoreMs', 0):.0f} ms, "
           f"OFS server {t.get('serverFeatureMs', 0):.1f} ms "
           + ('(laptop round trips)' if base.startswith('http://localhost') else '(App Runtime to the public endpoints)'))
    record = d.get('record') or {}

    code, d, ms = call(base, 'POST', '/api/explain', {'version': 'V1', 'record': record})
    top = d.get('top', [])
    report('explain (SHAP)', code == 200 and len(top) > 0,
           f"top feature {top[0]['feature'] if top else None}, {d.get('ms', 0) / 1000:.1f} s on the warehouse")

    code, d, ms = call(base, 'POST', '/api/feed', {'count': 5, 'fraudRate': 0.2})
    rows = d.get('rows', [])
    report('live feed', code == 200 and len(rows) == 5,
           f"{len(rows)} events scored + ingested, decisions {sorted({r['decision'] for r in rows})}, "
           f"batch decision {d.get('timings', {}).get('decisionMs', 0):.0f} ms")

    code, d, ms = call(base, 'GET', '/api/rollout')
    report('rollout', code == 200 and d.get('split') is not None and len(d.get('versions', [])) >= 2,
           f"split {d.get('split')}, {len(d.get('versions', []))} versions, "
           f"{len(d.get('traffic', []))} traffic rows (captured logs)")

    code, d, ms = call(base, 'GET', '/api/monitor')
    report('monitor', code == 200 and 'ab' in d,
           f"{len(d.get('ab') or [])} A/B rows, {len(d.get('auc') or [])} monitor AUC points, "
           f"window {d.get('window')}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[1])
    ap.add_argument('--url', help='check an app that is already running')
    ap.add_argument('--port', type=int, default=3418)
    args = ap.parse_args()
    (HERE / '.logs').mkdir(exist_ok=True)
    proc = None
    if args.url:
        base = args.url.rstrip('/')
        if not base.startswith(('http://localhost', 'http://127.')):
            # A deployed app's endpoint takes the caller's PAT (the demo PAT from ./demo.sh setup).
            sys.path.insert(0, str(HERE / 'source_ofs'))
            import demo_config as cfg
            pat = cfg.read_pat()
            if not pat:
                sys.exit('No PAT: run ./demo.sh setup, or set SNOWFLAKE_PAT_FILE')
            HEADERS['Authorization'] = f'Snowflake Token="{pat}"'
            code = requests.get(base + '/status', headers=HEADERS, timeout=60).status_code
            report('endpoint auth', code == 200, f'/status HTTP {code} with the demo PAT')
            if code != 200:
                sys.exit(1)
    else:
        print(f'Starting the app on port {args.port} (log in .logs/app-smoke.log) ...', flush=True)
        proc, base = start_app(args.port)
    try:
        run_checks(base)
    except requests.RequestException as e:
        report('request', False, str(e)[:200])
    finally:
        if proc:
            os.killpg(proc.pid, signal.SIGTERM)
    passed = sum(RESULTS)
    print(f'{passed}/{len(RESULTS)} checks passed')
    sys.exit(0 if RESULTS and all(RESULTS) else 1)


if __name__ == '__main__':
    main()
