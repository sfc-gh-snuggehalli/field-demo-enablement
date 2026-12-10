"""
Top up recent transactions so the 1h / 24h / 7d online windows reflect "now".

The synthetic history ends when notebook 00 ran. Run this before a demo (the next morning,
say): it appends a few hours of fresh traffic to TRANSACTIONS. The tiled view picks it up on
its next 1-minute refresh; the continuous stream view only counts events that are ingested,
so the app's live feed and burst are what move those.

    uv run python source_ofs/refresh_recent.py --hours 6
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import demo_config as cfg  # noqa: E402
from data_gen import recent_transactions  # noqa: E402

if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--hours', type=float, default=6)
    ap.add_argument('--per-hour', type=int, default=150)
    args = ap.parse_args()

    session = cfg.get_session()
    cfg.use_context(session, cfg.SOURCE_SCHEMA)
    profiles = session.table(cfg.CUSTOMER_PROFILES_TABLE).to_pandas()
    df = recent_transactions(profiles, hours=args.hours, per_hour=args.per_hour)
    session.create_dataframe(df).write.mode('append').save_as_table(cfg.TRANSACTIONS_TABLE, column_order='name')
    print(f'Appended {len(df):,} transactions covering the last {args.hours:g} h '
          f'({df.IS_FRAUD.mean():.1%} fraud) to {cfg.TRANSACTIONS_TABLE}')
