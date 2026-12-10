"""
Synthetic card-transaction data for the fraud-detection-ofs demo.

Replaces the `utils.generate_synthetic_fraud_data` / `generate_customer_profiles`
helpers the original notebooks imported but that were never committed.

Design choices that matter for the demo:
  * Timestamps end at `end_ts` (default: now, UTC, tz-naive). The tiled online
    aggregations (1h / 24h / 7d) are evaluated against wall-clock time, so data that
    ends weeks ago would serve empty windows. Use `recent_transactions` to top the
    table up right before a demo.
  * Fraud arrives in short bursts (account-takeover style): several high-value,
    odd-hour, card-not-present transactions within ~90 minutes. That gives the
    velocity aggregates real signal, so the model needs the Feature Store to see it.
  * Customer-level risk (new account, low credit score, prior fraud reports) raises
    the chance of being targeted, so profile features carry signal too.
  * A slice of fraud looks normal and some legitimate spend looks risky, which keeps
    AUC realistic (~0.95) instead of trivially perfect.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

import numpy as np
import pandas as pd

MERCHANT_CATEGORIES = ['grocery', 'retail', 'restaurant', 'gas', 'online', 'travel',
                       'electronics', 'entertainment']
FRAUD_CATEGORIES = ['online', 'electronics', 'travel', 'jewelry']


def _utc_now_naive() -> datetime:
    return datetime.now(timezone.utc).replace(tzinfo=None, microsecond=0)


def generate_customer_profiles(n_customers: int = 2000, seed: int = 42,
                               end_ts: datetime | None = None) -> pd.DataFrame:
    rng = np.random.default_rng(seed)
    end_ts = end_ts or _utc_now_naive()

    age_days = rng.gamma(shape=2.0, scale=700, size=n_customers).astype(int) + 5
    credit = np.clip(rng.normal(705, 70, n_customers), 450, 850).astype(int)
    avg_monthly = np.clip(rng.gamma(4.0, 8.0, n_customers), 3, 180).round(1)
    avg_amount = np.clip(rng.lognormal(4.0, 0.55, n_customers), 8, 900).round(2)
    prior_fraud = rng.choice([0, 0, 0, 0, 0, 0, 0, 1, 1, 2], size=n_customers)

    return pd.DataFrame({
        'CUSTOMER_ID': [f'CUST_{i:06d}' for i in range(1, n_customers + 1)],
        'ACCOUNT_CREATED_DATE': [end_ts - timedelta(days=int(d)) for d in age_days],
        'ACCOUNT_AGE_DAYS': age_days,
        'CREDIT_SCORE': credit,
        'AVG_MONTHLY_TRANSACTIONS': avg_monthly,
        'AVG_TRANSACTION_AMOUNT': avg_amount,
        'NUM_CARDS_ON_FILE': rng.choice([1, 1, 1, 2, 2, 3, 4], size=n_customers),
        'IS_PREMIUM_MEMBER': (rng.random(n_customers) < 0.22).astype(int),
        'NUM_PREVIOUS_FRAUD_REPORTS': prior_fraud,
    })


def _customer_risk(profiles: pd.DataFrame) -> np.ndarray:
    """Relative probability that a customer is targeted by fraud."""
    risk = (
        1.0
        + 2.0 * (profiles['ACCOUNT_AGE_DAYS'] < 120)
        + 1.5 * (profiles['CREDIT_SCORE'] < 620)
        + 1.2 * profiles['NUM_PREVIOUS_FRAUD_REPORTS']
        - 0.4 * profiles['IS_PREMIUM_MEMBER']
    ).clip(lower=0.3)
    return (risk / risk.sum()).to_numpy()


def _legit_hours(rng, n):
    # Daytime-heavy distribution with a light late-evening tail.
    hours = np.arange(24)
    weights = np.array([0.4, 0.2, 0.15, 0.1, 0.1, 0.3, 1.0, 2.0, 3.5, 4.5, 5.0, 5.5,
                        6.0, 5.5, 5.0, 5.0, 5.5, 6.0, 6.0, 5.5, 4.5, 3.5, 2.0, 1.0])
    return rng.choice(hours, size=n, p=weights / weights.sum())


def generate_transactions(profiles: pd.DataFrame, n_transactions: int = 100_000,
                          fraud_ratio: float = 0.02, days: int = 30, seed: int = 42,
                          end_ts: datetime | None = None,
                          id_prefix: str = 'TXN') -> pd.DataFrame:
    rng = np.random.default_rng(seed)
    end_ts = end_ts or _utc_now_naive()
    start_ts = end_ts - timedelta(days=days)
    span_s = int((end_ts - start_ts).total_seconds())

    n_cust = len(profiles)
    cust_ids = profiles['CUSTOMER_ID'].to_numpy()
    base_amt = profiles['AVG_TRANSACTION_AMOUNT'].to_numpy()
    intl_prop = np.clip(rng.beta(1.2, 18, n_cust), 0, 0.6)
    cp_prop = np.clip(rng.beta(6, 2, n_cust), 0.15, 0.98)

    # ---- legitimate traffic, spread by each customer's activity level
    n_fraud_target = int(n_transactions * fraud_ratio)
    n_legit = n_transactions - n_fraud_target
    activity = profiles['AVG_MONTHLY_TRANSACTIONS'].to_numpy()
    c_idx = rng.choice(n_cust, size=n_legit, p=activity / activity.sum())

    day_offsets = rng.integers(0, days, n_legit)
    hours = _legit_hours(rng, n_legit)
    secs = day_offsets * 86400 + hours * 3600 + rng.integers(0, 3600, n_legit)
    secs = np.minimum(secs, span_s - 1)
    legit_ts = pd.to_datetime(start_ts) + pd.to_timedelta(secs, unit='s')

    legit_amt = base_amt[c_idx] * rng.lognormal(0, 0.55, n_legit)
    # Occasional big legitimate purchase (keeps "high amount" from being a perfect rule)
    big = rng.random(n_legit) < 0.04
    legit_amt[big] *= rng.uniform(3, 10, big.sum())
    # Legitimate night owls and travellers (keeps hour / international from being rules)
    night = rng.random(n_legit) < 0.06
    hours = np.where(night, rng.choice([0, 1, 2, 3, 4, 23], size=n_legit), hours)
    secs = day_offsets * 86400 + hours * 3600 + rng.integers(0, 3600, n_legit)
    secs = np.minimum(secs, span_s - 1)
    legit_ts = pd.to_datetime(start_ts) + pd.to_timedelta(secs, unit='s')

    legit = pd.DataFrame({
        'CUSTOMER_ID': cust_ids[c_idx],
        'TRANSACTION_TIMESTAMP': legit_ts,
        'TRANSACTION_AMOUNT': legit_amt.round(2),
        'CARD_PRESENT': (rng.random(n_legit) < cp_prop[c_idx]).astype(int),
        'IS_INTERNATIONAL': (rng.random(n_legit) < intl_prop[c_idx]).astype(int),
        'MERCHANT_CATEGORY': rng.choice(MERCHANT_CATEGORIES, size=n_legit),
        'IS_FRAUD': 0,
    })

    # ---- fraud bursts on risk-weighted customers
    risk = _customer_risk(profiles)
    rows, produced = [], 0
    while produced < n_fraud_target:
        ci = rng.choice(n_cust, p=risk)
        burst = int(rng.choice([1, 2, 3, 4, 5, 6, 8], p=[0.12, 0.13, 0.2, 0.2, 0.15, 0.12, 0.08]))
        camouflaged = rng.random() < 0.35          # fraud that looks like normal spend
        odd = rng.random() < 0.45
        start_hour = int(rng.choice([0, 1, 2, 3, 4, 23])) if odd else int(rng.integers(8, 22))
        day = int(rng.integers(0, days))
        t0 = start_ts + timedelta(days=day, hours=start_hour, seconds=int(rng.integers(0, 3600)))
        for _ in range(burst):
            t0 = t0 + timedelta(seconds=int(rng.integers(45, 900)))
            if t0 >= end_ts:
                break
            mult = rng.uniform(0.7, 2.2) if camouflaged else rng.uniform(1.8, 9)
            rows.append({
                'CUSTOMER_ID': cust_ids[ci],
                'TRANSACTION_TIMESTAMP': t0,
                'TRANSACTION_AMOUNT': round(float(base_amt[ci] * mult + rng.uniform(0, 40)), 2),
                'CARD_PRESENT': int(rng.random() < (0.7 if camouflaged else 0.35)),
                'IS_INTERNATIONAL': int(rng.random() < (0.08 if camouflaged else 0.45)),
                'MERCHANT_CATEGORY': str(rng.choice(FRAUD_CATEGORIES)),
                'IS_FRAUD': 1,
            })
            produced += 1
    fraud = pd.DataFrame(rows)

    df = pd.concat([legit, fraud], ignore_index=True)
    df['TRANSACTION_TIMESTAMP'] = pd.to_datetime(df['TRANSACTION_TIMESTAMP']).dt.floor('s')
    df = df.sort_values('TRANSACTION_TIMESTAMP').reset_index(drop=True)
    df.insert(1, 'TRANSACTION_ID', [f'{id_prefix}_{seed}_{i:08d}' for i in range(len(df))])
    ts = df['TRANSACTION_TIMESTAMP']
    df['TRANSACTION_HOUR'] = ts.dt.hour.astype(int)
    df['TRANSACTION_DAY_OF_WEEK'] = ts.dt.dayofweek.astype(int)
    df['IS_WEEKEND'] = (df['TRANSACTION_DAY_OF_WEEK'] >= 5).astype(int)
    return df[[
        'CUSTOMER_ID', 'TRANSACTION_ID', 'TRANSACTION_TIMESTAMP', 'TRANSACTION_AMOUNT',
        'TRANSACTION_HOUR', 'TRANSACTION_DAY_OF_WEEK', 'IS_WEEKEND', 'CARD_PRESENT',
        'IS_INTERNATIONAL', 'MERCHANT_CATEGORY', 'IS_FRAUD',
    ]]


def generate_synthetic_fraud_data(n_transactions: int = 100_000, fraud_ratio: float = 0.02,
                                  seed: int = 42, n_customers: int = 2000,
                                  end_ts: datetime | None = None):
    """Return (transactions_df, customer_profiles_df) with a shared clock."""
    end_ts = end_ts or _utc_now_naive()
    profiles = generate_customer_profiles(n_customers, seed=seed, end_ts=end_ts)
    txns = generate_transactions(profiles, n_transactions, fraud_ratio, seed=seed, end_ts=end_ts)
    return txns, profiles


def recent_transactions(profiles: pd.DataFrame, hours: float = 24, per_hour: int = 150,
                        seed: int | None = None) -> pd.DataFrame:
    """Fresh traffic for the last `hours`, ending now. Used to keep online windows warm."""
    seed = int(datetime.now().timestamp()) if seed is None else seed
    days = max(hours / 24.0, 1 / 24)
    n = max(int(hours * per_hour), 50)
    df = generate_transactions(profiles, n, fraud_ratio=0.02, days=1, seed=seed,
                               id_prefix='TXN_TOPUP')
    # Compress the generated day into the requested window ending now.
    end = _utc_now_naive()
    span = (df['TRANSACTION_TIMESTAMP'].max() - df['TRANSACTION_TIMESTAMP'].min()) or pd.Timedelta(seconds=1)
    frac = (df['TRANSACTION_TIMESTAMP'] - df['TRANSACTION_TIMESTAMP'].min()) / span
    df['TRANSACTION_TIMESTAMP'] = (pd.Timestamp(end) - pd.Timedelta(days=days) * (1 - frac)).dt.floor('s')
    ts = df['TRANSACTION_TIMESTAMP']
    df['TRANSACTION_HOUR'] = ts.dt.hour.astype(int)
    df['TRANSACTION_DAY_OF_WEEK'] = ts.dt.dayofweek.astype(int)
    df['IS_WEEKEND'] = (df['TRANSACTION_DAY_OF_WEEK'] >= 5).astype(int)
    return df


if __name__ == '__main__':
    t, p = generate_synthetic_fraud_data()
    print(t.head())
    print(f'{len(t):,} txns, fraud {t.IS_FRAUD.mean():.2%}, customers {t.CUSTOMER_ID.nunique():,}')
    print('range', t.TRANSACTION_TIMESTAMP.min(), '->', t.TRANSACTION_TIMESTAMP.max())
    print(p.describe().T[['mean', 'min', 'max']])
