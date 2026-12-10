"""
OFS Fraud Detection — baseline training (runs as an ML Job on SPCS).

Loads FRAUD_TRAINING_DATA (point-in-time correct, generated from the Feature Store),
trains XGBoost, logs the run to Experiment Tracking and registers the model version
*inside the job*, so the serialized model never round-trips through a laptop with a
different xgboost version.

Environment variables (set by notebook 02 via submit_directory):
    DATABASE, SCHEMA, EXPERIMENT_NAME, MODEL_NAME
    VERSION_NAME      model version to register (default V1); REGISTER_MODEL=false skips it
    EXCLUDE_FEATURE_PREFIXES  comma-separated column prefixes to leave out (V1 uses RT_, so it
                      trains without the continuous stream features)
    N_ESTIMATORS      200
    MAX_DEPTH         5
    LEARNING_RATE     0.05
    SUBSAMPLE         0.8
    COLSAMPLE_BYTREE  0.8
    MIN_CHILD_WEIGHT  1
"""
import os
import time

import pandas as pd
import xgboost as xgb
from sklearn.metrics import classification_report
from sklearn.model_selection import train_test_split
from snowflake.ml.experiment import ExperimentTracking
from snowflake.snowpark import Session

from metrics import calculate_metrics, registry_metrics

DATABASE         = os.environ.get('DATABASE',         'FRAUD_OFS_DEMO_DB')
SCHEMA           = os.environ.get('SCHEMA',           'ML_PIPELINE')
EXPERIMENT_NAME  = os.environ.get('EXPERIMENT_NAME',  'FRAUD_OFS_EXPERIMENT')
MODEL_NAME       = os.environ.get('MODEL_NAME',       'FRAUD_OFS_MODEL')
VERSION_NAME     = os.environ.get('VERSION_NAME',     'V1')
REGISTER_MODEL   = os.environ.get('REGISTER_MODEL',   'true').lower() == 'true'
EXCLUDE_PREFIXES = tuple(p for p in os.environ.get('EXCLUDE_FEATURE_PREFIXES', '').split(',') if p)

N_ESTIMATORS     = int(os.environ.get('N_ESTIMATORS',    '200'))
MAX_DEPTH        = int(os.environ.get('MAX_DEPTH',        '5'))
LEARNING_RATE    = float(os.environ.get('LEARNING_RATE',  '0.05'))
SUBSAMPLE        = float(os.environ.get('SUBSAMPLE',      '0.8'))
COLSAMPLE_BYTREE = float(os.environ.get('COLSAMPLE_BYTREE', '0.8'))
MIN_CHILD_WEIGHT = float(os.environ.get('MIN_CHILD_WEIGHT', '1'))

# Candidate inputs; the job keeps the ones present in the training table. RT_* columns
# come from the continuous stream aggregation view when notebook 01 registered it.
FEATURE_COLS = [
    'ACCOUNT_AGE_DAYS', 'CREDIT_SCORE', 'AVG_MONTHLY_TRANSACTIONS',
    'AVG_TRANSACTION_AMOUNT', 'NUM_CARDS_ON_FILE', 'IS_PREMIUM_MEMBER',
    'NUM_PREVIOUS_FRAUD_REPORTS',
    'AVG_TXN_AMT_1H', 'AVG_TXN_AMT_24H', 'AVG_TXN_AMT_7D',
    'STD_TXN_AMT_24H', 'STD_TXN_AMT_7D',
    'MAX_TXN_AMT_24H', 'MAX_TXN_AMT_7D', 'MIN_TXN_AMT_7D',
    'SUM_TXN_AMT_24H', 'SUM_TXN_AMT_7D',
    'TXN_COUNT_1H', 'TXN_COUNT_24H', 'TXN_COUNT_7D',
    'INTL_RATIO_24H', 'INTL_RATIO_7D',
    'CARD_PRESENT_RATIO_24H', 'CARD_PRESENT_RATIO_7D',
    'AVG_TXN_HOUR_7D', 'STD_TXN_HOUR_7D',
    'RT_TXN_COUNT_10M', 'RT_TXN_COUNT_1H', 'RT_SUM_TXN_AMT_1H', 'RT_MAX_TXN_AMT_1H',
    'RT_RISK_SCORE_SUM_1H',
    'TRANSACTION_AMOUNT', 'TRANSACTION_HOUR', 'TRANSACTION_DAY_OF_WEEK',
    'IS_WEEKEND', 'CARD_PRESENT', 'IS_INTERNATIONAL',
]
LABEL_COL = 'IS_FRAUD'


def load_split(session):
    """Deterministic 80/20 split shared by train.py and hpo.py."""
    pdf = session.table(f'{DATABASE}.{SCHEMA}.FRAUD_TRAINING_DATA').to_pandas()
    features = [c for c in FEATURE_COLS if c in pdf.columns and not c.startswith(EXCLUDE_PREFIXES or ('\0',))]
    missing = [c for c in FEATURE_COLS if c not in pdf.columns]
    if missing:
        print(f'  Not in training table (skipped): {missing}')
    if EXCLUDE_PREFIXES:
        print(f'  Excluded by prefix {EXCLUDE_PREFIXES}: {[c for c in FEATURE_COLS if c.startswith(EXCLUDE_PREFIXES)]}')
    X = pdf[features].astype('float64').fillna(0.0)
    y = pdf[LABEL_COL].fillna(0).astype(int)
    return train_test_split(X, y, test_size=0.2, random_state=42, stratify=y), features


def register(session, model, X_test, metrics, version_name, comment):
    from snowflake.ml.model import type_hints
    from snowflake.ml.registry import Registry

    reg = Registry(session=session, database_name=DATABASE, schema_name=SCHEMA)
    try:
        existing = {v.version_name.upper() for v in reg.get_model(MODEL_NAME).versions()}
    except Exception:
        existing = set()
    if version_name.upper() in existing:
        # Re-running the notebook must not fail or silently replace a served version.
        print(f'{MODEL_NAME}:{version_name} already registered; skipping. '
              f'Set VERSION_NAME to register this run as a new version.')
        return None
    mv = reg.log_model(
        model=model,
        model_name=MODEL_NAME,
        version_name=version_name,
        sample_input_data=X_test.head(100),
        metrics=registry_metrics(metrics),
        comment=comment,
        target_platforms=[type_hints.TargetPlatform.SNOWPARK_CONTAINER_SERVICES,
                          type_hints.TargetPlatform.WAREHOUSE],
        options={'enable_explainability': True},
    )
    print(f'Registered: {MODEL_NAME}:{version_name}')
    return mv


def save_test_set(session, X_test, y_test, version_name):
    """Held-out rows in this version's input order; clients read model inputs from it."""
    test_df = pd.concat([X_test.reset_index(drop=True), y_test.reset_index(drop=True)], axis=1)
    session.create_dataframe(test_df).write.mode('overwrite').save_as_table(
        f'{DATABASE}.{SCHEMA}.FRAUD_TEST_DATA_{version_name.upper()}')


def main():
    print('=== OFS Fraud Detection Training (ML Job) ===')
    session = Session.builder.getOrCreate()

    (X_train, X_test, y_train, y_test), features = load_split(session)
    print(f'  {len(features)} features | Train {len(X_train):,} | Test {len(X_test):,} '
          f'| fraud rate {y_train.mean():.2%}')

    scale_pos_weight = int((y_train == 0).sum()) / max(int((y_train == 1).sum()), 1)
    params = {
        'n_estimators': N_ESTIMATORS, 'max_depth': MAX_DEPTH, 'learning_rate': LEARNING_RATE,
        'scale_pos_weight': scale_pos_weight, 'subsample': SUBSAMPLE,
        'colsample_bytree': COLSAMPLE_BYTREE, 'min_child_weight': MIN_CHILD_WEIGHT,
        'random_state': 42, 'eval_metric': 'logloss',
    }
    print(f'Training XGBoost {params}')
    model = xgb.XGBClassifier(**params).fit(X_train, y_train)

    y_proba = model.predict_proba(X_test)[:, 1]
    y_pred = (y_proba >= 0.5).astype(int)
    print(classification_report(y_test, y_pred, target_names=['Legitimate', 'Fraud']))
    metrics = calculate_metrics(y_test.values, y_pred, y_proba, X_test['TRANSACTION_AMOUNT'].values)
    for k, v in metrics.items():
        print(f'  {k}: {v:.4f}' if isinstance(v, float) else f'  {k}: {v}')

    exp = ExperimentTracking(session=session, database_name=DATABASE, schema_name=SCHEMA)
    exp.set_experiment(EXPERIMENT_NAME)
    with exp.start_run(f'xgb_ofs_{VERSION_NAME.lower()}_{int(time.time())}'):
        exp.log_params({k: str(round(v, 4) if isinstance(v, float) else v) for k, v in params.items()}
                       | {'run_type': 'ofs_ml_job', 'n_features': str(len(features))})
        exp.log_metrics({f'test_{k}': v for k, v in registry_metrics(metrics).items()})

    save_test_set(session, X_test, y_test, VERSION_NAME)

    if REGISTER_MODEL:
        register(session, model, X_test, metrics, VERSION_NAME,
                 f'Baseline XGBoost (ML Job, {len(features)} features'
                 f'{", no stream features" if EXCLUDE_PREFIXES else ""}) | AUC {metrics["auc_roc"]:.4f} | '
                 f'$ capture @2.5% {metrics["fraud_usd_capture_at_2_5pct"]:.1%}')

    print('\n=== Training Complete ===')
    print(f'AUC-ROC  : {metrics["auc_roc"]:.4f}')
    print(f'$ capture: {metrics["fraud_usd_capture_at_0_5pct"]:.1%} @0.5% | '
          f'{metrics["fraud_usd_capture_at_2_5pct"]:.1%} @2.5%')


if __name__ == '__main__':
    main()
