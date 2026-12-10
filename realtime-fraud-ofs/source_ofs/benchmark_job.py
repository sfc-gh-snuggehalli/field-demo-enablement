"""
In-region latency benchmark (runs as an ML Job on the training compute pool).

From inside Snowflake, the real-time path uses the SPCS-internal endpoints, so this
measures what an application co-located with Snowflake would see, without the public
internet hop a laptop adds. Results go to ML_PIPELINE.LATENCY_BENCHMARK, which the
Command Center shows next to its client-side timings.

Stages measured per request (one customer, all online feature views in parallel):
    ofs_read     client-observed online feature read (slowest view)
    model        one predict-proba call to the model service's internal endpoint
    end_to_end   features + model

Auth: the job presents its own mounted SPCS session token; no PAT is passed in.
"""
import os
import random
import sys
import time
from datetime import datetime, timezone

import numpy as np
import pandas as pd
from snowflake.snowpark import Session

sys.path.insert(0, os.path.dirname(__file__))
import demo_config as cfg  # noqa: E402
from ofs_client import FraudClient  # noqa: E402

N = int(os.environ.get('BENCH_N', '300'))
SERVICE = os.environ.get('BENCH_SERVICE', cfg.SVC_V2)


def internal_service_url(session, service):
    fq = f'{cfg.DATABASE}.{cfg.ML_SCHEMA}.{service}'
    dns = session.sql(f'DESC SERVICE {fq}').collect()[0].as_dict()['dns_name']
    ep = [r.as_dict() for r in session.sql(f'SHOW ENDPOINTS IN SERVICE {fq}').collect()]
    port = next((e['port'] for e in ep if e.get('name') == 'inference'), ep[0]['port'])
    return f'http://{dns}:{port}'


def pct(a, q):
    return float(np.percentile(np.asarray(a), q)) if a else None


def main():
    session = Session.builder.getOrCreate()
    token = open('/snowflake/session/token').read().strip()
    client = FraudClient(session, internal=True, token=token,
                         gateway_url=internal_service_url(session, SERVICE))
    print('OFS query:', client.query_url, '| model:', client.gateway_url, '| views:', [v for v, _ in client.views])

    customers = [r[0] for r in session.sql(
        f'SELECT CUSTOMER_ID FROM {cfg.CUSTOMER_PROFILES_TABLE} SAMPLE (300 ROWS)').collect()]
    txn = {'TRANSACTION_AMOUNT': 120.0, 'TRANSACTION_HOUR': 14, 'CARD_PRESENT': 1, 'IS_INTERNATIONAL': 0}

    for c in customers[:20]:  # warm connections
        client.read_features(c)

    ofs, model, e2e, server, errors = [], [], [], [], 0
    for _ in range(N):
        c = random.choice(customers)
        t0 = time.perf_counter()
        feats, lat, srv, errs = client.read_features(c)
        t1 = time.perf_counter()
        try:
            client.score([client.build_record(feats, txn)])
        except Exception as e:
            errors += 1
            if errors <= 3:
                print('score error:', str(e)[:200])
            continue
        t2 = time.perf_counter()
        if errs:
            errors += 1
        ofs.append((t1 - t0) * 1000)
        model.append((t2 - t1) * 1000)
        e2e.append((t2 - t0) * 1000)
        server.append(max(v or 0 for v in srv.values()))

    run_at = datetime.now(timezone.utc).replace(tzinfo=None)
    rows = []
    for stage, arr in (('ofs_server', server), ('ofs_read', ofs), ('model', model), ('end_to_end', e2e)):
        rows.append({'RUN_AT': run_at, 'STAGE': stage, 'N': len(arr), 'P50_MS': pct(arr, 50),
                     'P95_MS': pct(arr, 95), 'P99_MS': pct(arr, 99), 'ERRORS': errors,
                     'SERVICE': SERVICE, 'SOURCE': 'ml_job_in_region'})
        print(f'{stage:11s} n={len(arr)} p50={pct(arr, 50)} p95={pct(arr, 95)} p99={pct(arr, 99)}')
    session.create_dataframe(pd.DataFrame(rows)).write.mode('append').save_as_table(cfg.BENCHMARK_TABLE)
    print(f'Wrote {len(rows)} rows to {cfg.BENCHMARK_TABLE} (errors: {errors})')


if __name__ == '__main__':
    main()
