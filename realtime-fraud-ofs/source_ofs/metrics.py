"""
Evaluation metrics shared by train.py (ML Job baseline) and hpo.py (Tuner HPO).

Besides the usual classification metrics this reports *dollar* capture: the share of
fraud dollars caught when only the riskiest q% of transactions are flagged. That is
how card and deposit fraud teams size a model (a review queue has a fixed capacity),
and it is the number fraud buyers quote, so the demo puts it next to AUC.
"""
import numpy as np
from sklearn.metrics import (
    accuracy_score, average_precision_score, confusion_matrix, f1_score,
    precision_score, recall_score, roc_auc_score,
)

CAPTURE_RATES = (0.005, 0.025)


def dollar_capture(y_true, y_proba, amounts, rate):
    y_true = np.asarray(y_true, dtype=float)
    amounts = np.asarray(amounts, dtype=float)
    fraud_dollars = float((amounts * y_true).sum())
    if fraud_dollars <= 0:
        return 0.0
    k = max(int(len(y_proba) * rate), 1)
    top = np.argsort(-np.asarray(y_proba))[:k]
    return float((amounts[top] * y_true[top]).sum() / fraud_dollars)


def calculate_metrics(y_true, y_pred, y_proba, amounts=None):
    tn, fp, fn, tp = confusion_matrix(y_true, y_pred, labels=[0, 1]).ravel()
    m = {
        'accuracy':           float(accuracy_score(y_true, y_pred)),
        'precision':          float(precision_score(y_true, y_pred, zero_division=0)),
        'recall':             float(recall_score(y_true, y_pred, zero_division=0)),
        'f1':                 float(f1_score(y_true, y_pred, zero_division=0)),
        'auc_roc':            float(roc_auc_score(y_true, y_proba)),
        'auc_pr':             float(average_precision_score(y_true, y_proba)),
        'true_positives':     int(tp),
        'false_positives':    int(fp),
        'true_negatives':     int(tn),
        'false_negatives':    int(fn),
        'false_positive_rate': float(fp / (fp + tn)) if (fp + tn) > 0 else 0.0,
    }
    if amounts is not None:
        for rate in CAPTURE_RATES:
            key = f'fraud_usd_capture_at_{str(rate * 100).rstrip("0").rstrip(".").replace(".", "_")}pct'
            m[key] = dollar_capture(y_true, y_proba, amounts, rate)
    return m


def registry_metrics(m):
    """Subset logged on the model version (shown in the app's rollout view)."""
    keys = ['auc_roc', 'auc_pr', 'recall', 'precision', 'f1', 'false_positive_rate',
            'fraud_usd_capture_at_0_5pct', 'fraud_usd_capture_at_2_5pct']
    out = {k: m[k] for k in keys if k in m}
    out['auc'] = m['auc_roc']
    return out
