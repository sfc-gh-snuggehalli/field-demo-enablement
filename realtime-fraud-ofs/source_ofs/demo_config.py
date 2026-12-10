"""
Shared configuration for the fraud-detection-ofs demo.

Every notebook, simulator script and ML Job imports names from here, so moving the
demo to another account is a matter of environment variables, not code edits.

Environment variables (all optional):
    FRAUD_OFS_CONNECTION   connections.toml entry (default: the default connection)
    FRAUD_OFS_DB           database                  (FRAUD_OFS_DEMO_DB)
    FRAUD_OFS_WH           warehouse                 (FRAUD_OFS_WH)
    FRAUD_OFS_ROLE         role used for setup       (ACCOUNTADMIN)
    FRAUD_OFS_ONLINE_SIZE  online service size       (S)
    FRAUD_OFS_TRAINING_POOL / FRAUD_OFS_INFERENCE_POOL
                           compute pools             (FRAUD_OFS_TRAINING_POOL / _INFERENCE_POOL)
    SNOWFLAKE_PAT          programmatic access token (required for OFS REST + Gateway)
    SNOWFLAKE_PAT_FILE     file holding the PAT, read when SNOWFLAKE_PAT is unset
    DEMO_EXPECTED_ACCOUNT  account the notebooks may run in (./demo.sh setup writes it to .env)

./demo.sh setup writes FRAUD_OFS_CONNECTION, SNOWFLAKE_PAT_FILE and DEMO_EXPECTED_ACCOUNT to
.env, and every demo.sh command loads it.
"""
import os

CONNECTION_NAME = os.getenv('FRAUD_OFS_CONNECTION') or None
DATABASE        = os.getenv('FRAUD_OFS_DB', 'FRAUD_OFS_DEMO_DB')
SOURCE_SCHEMA   = 'SOURCE_DATA'
FEATURE_SCHEMA  = 'FEATURE_STORE'
ML_SCHEMA       = 'ML_PIPELINE'
WAREHOUSE       = os.getenv('FRAUD_OFS_WH', 'FRAUD_OFS_WH')
ROLE            = os.getenv('FRAUD_OFS_ROLE', 'ACCOUNTADMIN')
PRODUCER_ROLE   = 'FRAUD_OFS_PRODUCER'
CONSUMER_ROLE   = 'FRAUD_OFS_CONSUMER'
ONLINE_SIZE     = os.getenv('FRAUD_OFS_ONLINE_SIZE', 'S')

TRAINING_POOL   = os.getenv('FRAUD_OFS_TRAINING_POOL', 'FRAUD_OFS_TRAINING_POOL')
INFERENCE_POOL  = os.getenv('FRAUD_OFS_INFERENCE_POOL', 'FRAUD_OFS_INFERENCE_POOL')

MODEL_NAME      = 'FRAUD_OFS_MODEL'
EXPERIMENT_NAME = 'FRAUD_OFS_EXPERIMENT'
GATEWAY_NAME    = 'FRAUD_OFS_GATEWAY'
SVC_V1          = 'FRAUD_OFS_SVC_V1'
SVC_V2          = 'FRAUD_OFS_SVC_V2'
MONITOR_NAME    = 'FRAUD_OFS_MONITOR'
GATEWAY_MONITOR = 'FRAUD_OFS_GATEWAY_MONITOR'

TRANSACTIONS_TABLE      = f'{DATABASE}.{SOURCE_SCHEMA}.TRANSACTIONS'
CUSTOMER_PROFILES_TABLE = f'{DATABASE}.{SOURCE_SCHEMA}.CUSTOMER_PROFILES'
TRAINING_TABLE          = f'{DATABASE}.{ML_SCHEMA}.FRAUD_TRAINING_DATA'
# Each version writes its own held-out set; V2 uses the superset of inputs.
TEST_TABLE              = f'{DATABASE}.{ML_SCHEMA}.FRAUD_TEST_DATA_V2'
GROUND_TRUTH_TABLE      = f'{DATABASE}.{ML_SCHEMA}.FRAUD_GROUND_TRUTH'
BENCHMARK_TABLE         = f'{DATABASE}.{ML_SCHEMA}.LATENCY_BENCHMARK'
MODEL_STAGE             = f'@{DATABASE}.{ML_SCHEMA}.ML_MODELS'
JOB_STAGE               = f'{DATABASE}.{ML_SCHEMA}.ML_JOB_STAGE'

PROFILE_FV_NAME, PROFILE_FV_VER = 'CUSTOMER_PROFILE_FEATURES', 'V1'
AGG_FV_NAME,     AGG_FV_VER     = 'CUSTOMER_TXN_AGG', 'V1'
STREAM_FV_NAME,  STREAM_FV_VER  = 'TXN_STREAM_VELOCITY', 'V1'
STREAM_SOURCE                   = 'TXN_EVENTS'

PROFILE_FEATURES = [
    'ACCOUNT_AGE_DAYS', 'CREDIT_SCORE', 'AVG_MONTHLY_TRANSACTIONS',
    'AVG_TRANSACTION_AMOUNT', 'NUM_CARDS_ON_FILE', 'IS_PREMIUM_MEMBER',
    'NUM_PREVIOUS_FRAUD_REPORTS',
]

AGG_FEATURES = [
    'AVG_TXN_AMT_1H', 'AVG_TXN_AMT_24H', 'AVG_TXN_AMT_7D',
    'STD_TXN_AMT_24H', 'STD_TXN_AMT_7D',
    'MAX_TXN_AMT_24H', 'MAX_TXN_AMT_7D', 'MIN_TXN_AMT_7D',
    'SUM_TXN_AMT_24H', 'SUM_TXN_AMT_7D',
    'TXN_COUNT_1H', 'TXN_COUNT_24H', 'TXN_COUNT_7D',
    'INTL_RATIO_24H', 'INTL_RATIO_7D',
    'CARD_PRESENT_RATIO_24H', 'CARD_PRESENT_RATIO_7D',
    'AVG_TXN_HOUR_7D', 'STD_TXN_HOUR_7D',
]

# Values describing the transaction being scored (sent by the caller, not looked up).
REQUEST_FEATURES = [
    'TRANSACTION_AMOUNT', 'TRANSACTION_HOUR', 'TRANSACTION_DAY_OF_WEEK',
    'IS_WEEKEND', 'CARD_PRESENT', 'IS_INTERNATIONAL',
]

# Candidate model inputs. Training keeps the ones present in FRAUD_TRAINING_DATA, and
# scoring clients read the exact order back from the registered model signature.
MODEL_FEATURES = PROFILE_FEATURES + AGG_FEATURES + REQUEST_FEATURES

LABEL_COL = 'IS_FRAUD'

# Chosen on FRAUD_TEST_DATA: V1 catches 91% of fraud at a 4.5% false-positive rate at 0.5.
DECLINE_THRESHOLD = 0.85
REVIEW_THRESHOLD  = 0.50


def read_pat():
    """Return the PAT from SNOWFLAKE_PAT or SNOWFLAKE_PAT_FILE, or None."""
    pat = os.getenv('SNOWFLAKE_PAT')
    if pat:
        return pat.strip()
    path = os.path.expanduser(os.getenv('SNOWFLAKE_PAT_FILE', '~/.snowflake/fraud_ofs_pat'))
    if os.path.exists(path):
        with open(path) as f:
            return f.read().strip()
    return None


def get_session(use_pat=True):
    """Snowpark session: the active session inside Snowflake, else a local connection.

    Locally the connection authenticates with the PAT when one is available, so the
    Feature Store SDK can reuse it for online reads and stream ingest. SNOWFLAKE_PAT is
    exported as well, because the SDK falls back to it.
    """
    from snowflake.snowpark import Session

    try:
        from snowflake.snowpark.context import get_active_session
        return get_active_session()
    except Exception:
        pass

    import snowflake.connector

    params = {}
    if CONNECTION_NAME:
        params['connection_name'] = CONNECTION_NAME
    pat = read_pat() if use_pat else None
    if pat:
        os.environ['SNOWFLAKE_PAT'] = pat
        params.update(authenticator='PROGRAMMATIC_ACCESS_TOKEN', token=pat)
    params.update(role=ROLE, client_session_keep_alive=True)
    conn = snowflake.connector.connect(**params)
    session = Session.builder.configs({'connection': conn}).create()
    session.sql_simplifier_enabled = False
    return session


def check_account(session):
    """Stop unless the session is in DEMO_EXPECTED_ACCOUNT (when set). Returns the account."""
    account = session.sql('SELECT CURRENT_ACCOUNT_NAME()').collect()[0][0]
    expected = os.getenv('DEMO_EXPECTED_ACCOUNT')
    if expected and account.upper() != expected.upper():
        raise SystemExit(f'STOP: connected to {account}, but this demo may only run in {expected}. '
                         'Fix FRAUD_OFS_CONNECTION or re-run ./demo.sh setup.')
    return account


CHECKS = {}


def check(section, ok, evidence):
    """Print one CHECK line (./demo.sh build echoes these) and stop on FAIL."""
    status = 'PASS' if ok else 'FAIL'
    CHECKS[section] = (status, evidence)
    print(f'CHECK {section}: {status} | {evidence}')
    if not ok:
        raise AssertionError(f'CHECK {section} failed: fix the cause and re-run this section')


def use_context(session, schema=ML_SCHEMA):
    """Set role, warehouse, database and schema; tolerate objects that do not exist yet."""
    session.sql(f'USE ROLE {ROLE}').collect()
    for stmt in (f'USE WAREHOUSE {WAREHOUSE}', f'USE DATABASE {DATABASE}',
                 f'USE SCHEMA {DATABASE}.{schema}'):
        try:
            session.sql(stmt).collect()
        except Exception:
            pass
