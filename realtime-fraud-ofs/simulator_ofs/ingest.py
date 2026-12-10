#!/usr/bin/env python3
"""
OFS Fraud Simulator — stream ingest and freshness.

Reads the stream feature views for a customer, ingests N events through the REST Ingest
API, then polls until the online values change and reports ingest-to-queryable time.

Usage:
    uv run python simulator_ofs/ingest.py
    uv run python simulator_ofs/ingest.py -c CUST_000042 -n 5 --suspicious
"""
import argparse
import os
import random
import sys
import time
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'source_ofs'))
import demo_config as cfg  # noqa: E402
from ofs_client import FraudClient  # noqa: E402

WATCH = ['RT_TXN_COUNT_10M', 'RT_TXN_COUNT_1H', 'RT_SUM_TXN_AMT_1H', 'TRANSACTION_AMOUNT', 'RISK_SCORE']


def main():
    ap = argparse.ArgumentParser(description='OFS stream ingest + freshness')
    ap.add_argument('--customer', '-c')
    ap.add_argument('--num', '-n', type=int, default=3)
    ap.add_argument('--suspicious', action='store_true')
    args = ap.parse_args()

    session = cfg.get_session()
    cfg.use_context(session)
    client = FraudClient(session)
    customer = args.customer or session.sql(
        f'SELECT CUSTOMER_ID FROM {cfg.CUSTOMER_PROFILES_TABLE} SAMPLE (1 ROWS)').collect()[0][0]

    before, _, _, _ = client.read_features(customer)
    print(f'{customer} before: ' + ', '.join(f'{k}={before.get(k)}' for k in WATCH))

    now = datetime.now(timezone.utc).replace(tzinfo=None, microsecond=0)
    events = []
    for i in range(min(args.num, 50)):
        sus = args.suspicious
        events.append({
            'CUSTOMER_ID': customer,
            'TRANSACTION_ID': f'CLI_INGEST_{int(time.time() * 1000)}_{i}',
            # Distinct timestamps: continuous aggregates count one event per key and timestamp.
            'TRANSACTION_TIMESTAMP': now - timedelta(seconds=args.num - i),
            'TRANSACTION_AMOUNT': round(random.uniform(2000, 5000) if sus else random.lognormvariate(4, 0.8), 2),
            'TRANSACTION_HOUR': float(random.choice([1, 2, 3, 4]) if sus else random.randint(8, 20)),
            'IS_INTERNATIONAL': float(sus),
            'CARD_PRESENT': float(not sus),
        })

    t0 = time.perf_counter()
    accepted, ms = client.ingest(events)
    print(f'Ingested {accepted} event(s) in {ms:.0f} ms')

    for _ in range(100):
        after, _, _, _ = client.read_features(customer)
        if any(after.get(k) != before.get(k) for k in WATCH):
            print(f'Visible after {(time.perf_counter() - t0) * 1000:.0f} ms (from this client, two round trips included)')
            print(f'{customer} after:  ' + ', '.join(f'{k}={after.get(k)}' for k in WATCH))
            return
        time.sleep(0.1)
    print('No change after 10 s; check SHOW ONLINE FEATURE TABLES for setup_status.')


if __name__ == '__main__':
    main()
