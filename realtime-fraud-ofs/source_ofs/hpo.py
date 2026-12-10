"""
OFS Fraud Detection — hyperparameter optimisation (runs as an ML Job on SPCS).

Uses the Snowflake ML Tuner API (BayesOpt) when it is importable — it ships in the
Container Runtime image that ML Jobs run on, not in the pip wheel — and falls back to
a small random search otherwise. The winner is refit, evaluated with the same metrics
as the baseline, and registered as the candidate version (default V2).

Environment variables: DATABASE, SCHEMA, EXPERIMENT_NAME, MODEL_NAME, VERSION_NAME (V2),
NUM_TRIALS (10).
"""
import os
import time

import numpy as np
import xgboost as xgb
from sklearn.metrics import roc_auc_score
from snowflake.ml.experiment import ExperimentTracking
from snowflake.snowpark import Session

from metrics import calculate_metrics, registry_metrics
from train import (DATABASE, EXPERIMENT_NAME, SCHEMA, load_split, register,
                   save_test_set)

VERSION_NAME = os.environ.get('VERSION_NAME', 'V2')
NUM_TRIALS = int(os.environ.get('NUM_TRIALS', '10'))

SEARCH_SPACE = {
    'n_estimators':     (100, 500),
    'max_depth':        (3, 9),
    'learning_rate':    (0.02, 0.25),
    'min_child_weight': (1, 12),
}
# scale_pos_weight is fixed to the class ratio, as in the V1 baseline, so V2's probabilities
# stay on V1's scale and one set of decision thresholds is fair to both during a canary
# (the Gateway response does not say which version answered). Tuning it compresses scores.


def make_model(p, spw):
    return xgb.XGBClassifier(
        n_estimators=int(p['n_estimators']), max_depth=int(p['max_depth']),
        learning_rate=float(p['learning_rate']), scale_pos_weight=float(spw),
        min_child_weight=float(p['min_child_weight']), subsample=0.8, colsample_bytree=0.8,
        random_state=42, eval_metric='logloss',
    )


def tuner_search(session, X_train, y_train, X_val, y_val, spw):
    from snowflake.ml.data.data_connector import DataConnector
    from snowflake.ml.modeling import tune
    from snowflake.ml.modeling.tune import Tuner, TunerConfig, get_tuner_context
    from snowflake.ml.modeling.tune.search import BayesOpt

    train_pdf = X_train.assign(IS_FRAUD=y_train.values)
    val_pdf = X_val.assign(IS_FRAUD=y_val.values)
    dataset_map = {
        'train': DataConnector.from_dataframe(session.create_dataframe(train_pdf)),
        'val':   DataConnector.from_dataframe(session.create_dataframe(val_pdf)),
    }

    def train_fn():
        import xgboost as xgb
        from sklearn.metrics import roc_auc_score

        ctx = get_tuner_context()
        p = ctx.get_hyper_params()
        dm = ctx.get_dataset_map()
        tr, va = dm['train'].to_pandas(), dm['val'].to_pandas()
        xcols = [c for c in tr.columns if c != 'IS_FRAUD']
        model = xgb.XGBClassifier(
            n_estimators=int(p['n_estimators']), max_depth=int(p['max_depth']),
            learning_rate=float(p['learning_rate']), scale_pos_weight=spw,
            min_child_weight=float(p['min_child_weight']), subsample=0.8, colsample_bytree=0.8,
            random_state=42, eval_metric='logloss',
        ).fit(tr[xcols], tr['IS_FRAUD'])
        auc = roc_auc_score(va['IS_FRAUD'], model.predict_proba(va[xcols])[:, 1])
        ctx.report(metrics={'auc': float(auc)}, model=model)

    tuner = Tuner(
        train_func=train_fn,
        search_space={k: tune.uniform(lo, hi) for k, (lo, hi) in SEARCH_SPACE.items()},
        tuner_config=TunerConfig(metric='auc', mode='max', num_trials=NUM_TRIALS,
                                 search_alg=BayesOpt(utility_kwargs={'kind': 'ucb', 'kappa': 2.5}),
                                 max_concurrent_trials=1,
                                 # Each trial fits a plain single-node XGBClassifier, not a
                                 # distributed Snowflake trainer (XGBEstimator etc.).
                                 uses_snowflake_trainer=False),
    )
    results = tuner.run(dataset_map=dataset_map)
    best = results.best_result.iloc[0]
    params = {k: float(best[f'config/{k}']) for k in SEARCH_SPACE}
    return params, float(best['auc']), 'tuner_bayesopt'


def random_search(X_train, y_train, X_val, y_val, spw):
    rng = np.random.default_rng(7)
    best = (None, -1.0)
    for i in range(NUM_TRIALS):
        p = {k: rng.uniform(lo, hi) for k, (lo, hi) in SEARCH_SPACE.items()}
        auc = roc_auc_score(y_val, make_model(p, spw).fit(X_train, y_train).predict_proba(X_val)[:, 1])
        print(f'  trial {i + 1:2d}: auc={auc:.4f} {p}')
        if auc > best[1]:
            best = (p, auc)
    return best[0], best[1], 'random_search'


def main():
    print('=== OFS Fraud Detection HPO (ML Job) ===')
    session = Session.builder.getOrCreate()
    (X_train, X_test, y_train, y_test), features = load_split(session)

    # Hold out part of the training split for search; the test split stays untouched.
    cut = int(len(X_train) * 0.8)
    X_tr, X_val, y_tr, y_val = X_train.iloc[:cut], X_train.iloc[cut:], y_train.iloc[:cut], y_train.iloc[cut:]

    spw = int((y_train == 0).sum()) / max(int((y_train == 1).sum()), 1)
    try:
        params, val_auc, method = tuner_search(session, X_tr, y_tr, X_val, y_val, spw)
    except ImportError as e:
        print(f'Tuner API unavailable ({e}); using random search')
        params, val_auc, method = random_search(X_tr, y_tr, X_val, y_val, spw)
    print(f'Best ({method}) val AUC {val_auc:.4f}: {params} | scale_pos_weight {spw:.1f}')

    model = make_model(params, spw).fit(X_train, y_train)
    y_proba = model.predict_proba(X_test)[:, 1]
    y_pred = (y_proba >= 0.5).astype(int)
    metrics = calculate_metrics(y_test.values, y_pred, y_proba, X_test['TRANSACTION_AMOUNT'].values)
    print({k: round(v, 4) if isinstance(v, float) else v for k, v in metrics.items()})

    exp = ExperimentTracking(session=session, database_name=DATABASE, schema_name=SCHEMA)
    exp.set_experiment(EXPERIMENT_NAME)
    with exp.start_run(f'xgb_ofs_{VERSION_NAME.lower()}_{int(time.time())}'):
        exp.log_params({k: str(round(v, 4)) for k, v in params.items()}
                       | {'run_type': method, 'num_trials': str(NUM_TRIALS)})
        exp.log_metrics({f'test_{k}': v for k, v in registry_metrics(metrics).items()}
                        | {'val_auc': val_auc})

    save_test_set(session, X_test, y_test, VERSION_NAME)
    register(session, model, X_test, metrics, VERSION_NAME,
             f'Tuned XGBoost ({method}, {NUM_TRIALS} trials, {len(features)} features incl. stream) | AUC {metrics["auc_roc"]:.4f} | '
             f'$ capture @2.5% {metrics["fraud_usd_capture_at_2_5pct"]:.1%}')


if __name__ == '__main__':
    main()
