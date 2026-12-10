#!/usr/bin/env python3
"""
OFS Fraud Simulator — concurrent load test through OFS + Gateway.

Each worker scores one transaction at a time (feature reads in parallel, then the
Gateway). Reports TPS and p50/p95/p99 for feature reads and inference, as seen from this
client. Run notebook 05 for the in-region numbers.

Usage:
    uv run python simulator_ofs/load_test.py -n 200 -c 10
"""
import argparse
import os
import random
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'source_ofs'))
sys.path.insert(0, os.path.dirname(__file__))
import demo_config as cfg  # noqa: E402
from ofs_client import FraudClient, decide  # noqa: E402
from predict import random_txn  # noqa: E402


def main():
    ap = argparse.ArgumentParser(description='Concurrent OFS + Gateway load test')
    ap.add_argument('--num', '-n', type=int, default=100)
    ap.add_argument('--concurrency', '-c', type=int, default=10)
    args = ap.parse_args()

    session = cfg.get_session()
    cfg.use_context(session)
    client = FraudClient(session)
    customers = [r[0] for r in session.sql(f'SELECT CUSTOMER_ID FROM {cfg.CUSTOMER_PROFILES_TABLE}').collect()]

    def one(_):
        c = random.choice(customers)
        t0 = time.perf_counter()
        feats, _, server, _ = client.read_features(c)
        t1 = time.perf_counter()
        (p,), _, _ = client.score([client.build_record(feats, random_txn(random.random() < 0.25))])
        return (t1 - t0) * 1000, (time.perf_counter() - t1) * 1000, max(v or 0 for v in server.values()), decide(p)

    for _ in range(5):  # warm connections
        one(0)
    start = time.time()
    with ThreadPoolExecutor(max_workers=args.concurrency) as pool:
        results = list(pool.map(one, range(args.num)))
    elapsed = time.time() - start

    fs, inf, srv, dec = zip(*results)
    print(f'{args.num} transactions, {args.concurrency} concurrent: {args.num / elapsed:.1f} TPS')
    for name, arr in (('Feature reads (client)', fs), ('Feature reads (in Snowflake)', srv), ('Gateway inference', inf)):
        print(f'  {name:30s} p50 {np.percentile(arr, 50):7.1f}  p95 {np.percentile(arr, 95):7.1f}  p99 {np.percentile(arr, 99):7.1f} ms')
    print('  Decisions: ' + '  '.join(f'{d}={dec.count(d)}' for d in ('APPROVE', 'REVIEW', 'DECLINE')))


if __name__ == '__main__':
    main()
