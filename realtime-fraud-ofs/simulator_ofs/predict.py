#!/usr/bin/env python3
"""
OFS Fraud Simulator — score one transaction end to end.

  1. Read the customer's features from every online feature view (parallel REST calls)
  2. Score through the Gateway's stable URL
  3. Optionally stream the event into the feature store (--ingest)

Usage:
    uv run python simulator_ofs/predict.py
    uv run python simulator_ofs/predict.py -c CUST_000042 --suspicious --ingest
"""
import argparse
import os
import random
import sys
import time
from datetime import datetime, timezone

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'source_ofs'))
import demo_config as cfg  # noqa: E402
from ofs_client import FraudClient, decide  # noqa: E402


def random_txn(suspicious):
    if suspicious:
        return {'TRANSACTION_AMOUNT': round(random.uniform(1500, 5000), 2), 'TRANSACTION_HOUR': random.choice([0, 1, 2, 3, 4, 23]),
                'IS_INTERNATIONAL': int(random.random() < 0.7), 'CARD_PRESENT': int(random.random() < 0.3)}
    return {'TRANSACTION_AMOUNT': round(random.lognormvariate(4, 0.9), 2), 'TRANSACTION_HOUR': random.randint(8, 21),
            'IS_INTERNATIONAL': int(random.random() < 0.05), 'CARD_PRESENT': int(random.random() < 0.8)}


def main():
    ap = argparse.ArgumentParser(description='Score one transaction through OFS + Gateway')
    ap.add_argument('--customer', '-c')
    ap.add_argument('--suspicious', action='store_true')
    ap.add_argument('--ingest', action='store_true', help='stream the event in after scoring')
    args = ap.parse_args()

    session = cfg.get_session()
    cfg.use_context(session)
    client = FraudClient(session)
    customer = args.customer or session.sql(
        f'SELECT CUSTOMER_ID FROM {cfg.CUSTOMER_PROFILES_TABLE} SAMPLE (1 ROWS)').collect()[0][0]
    txn = random_txn(args.suspicious or random.random() < 0.3)
    now = datetime.now(timezone.utc).replace(tzinfo=None, microsecond=0)

    print(f'{customer}  ${txn["TRANSACTION_AMOUNT"]:,.2f} at {txn["TRANSACTION_HOUR"]}:00  '
          f'intl={txn["IS_INTERNATIONAL"]} card_present={txn["CARD_PRESENT"]}')

    t0 = time.perf_counter()
    feats, lat, server, errs = client.read_features(customer)
    t1 = time.perf_counter()
    (prob,), score_ms, _ = client.score([client.build_record(feats, {**txn, 'TRANSACTION_TIMESTAMP': now})])
    print(f'\nFeature reads: {(t1 - t0) * 1000:.0f} ms from here; inside Snowflake: '
          + ', '.join(f'{v} {s} ms' for v, s in server.items()))
    for v, e in errs.items():
        print(f'  {v}: {e}')
    print(f'Gateway score: {score_ms:.0f} ms')
    print(f'\nFraud probability {prob:.1%} -> {decide(prob)}')

    if args.ingest:
        accepted, ms = client.ingest([{'CUSTOMER_ID': customer, 'TRANSACTION_ID': f'CLI_{int(time.time() * 1000)}',
                                        'TRANSACTION_TIMESTAMP': now, **{k: float(v) for k, v in txn.items()}}])
        print(f'Streamed into the feature store: {accepted} event, {ms:.0f} ms')


if __name__ == '__main__':
    main()
