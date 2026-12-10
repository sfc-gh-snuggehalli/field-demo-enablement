"""
Create the demo database, warehouse, roles, Feature Store schema and the
Postgres-backed Online Service, then wait for the service to reach RUNNING.

Idempotent: safe to re-run. Notebook 00 calls the same steps interactively; this
script exists so the slow part (online service provisioning, ~8-10 min) can be
started headlessly.

    uv run python source_ofs/setup_infra.py
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(__file__))
import demo_config as cfg  # noqa: E402


def create_base_objects(session):
    session.sql(f'USE ROLE {cfg.ROLE}').collect()
    session.sql(f'CREATE DATABASE IF NOT EXISTS {cfg.DATABASE}').collect()
    for schema in (cfg.SOURCE_SCHEMA, cfg.FEATURE_SCHEMA, cfg.ML_SCHEMA):
        session.sql(f'CREATE SCHEMA IF NOT EXISTS {cfg.DATABASE}.{schema}').collect()
    session.sql(
        f'CREATE WAREHOUSE IF NOT EXISTS {cfg.WAREHOUSE} WITH WAREHOUSE_SIZE = XSMALL '
        f"AUTO_SUSPEND = 60 AUTO_RESUME = TRUE COMMENT = 'fraud-detection-ofs demo'"
    ).collect()
    cfg.use_context(session)
    for role in (cfg.PRODUCER_ROLE, cfg.CONSUMER_ROLE):
        session.sql(f'CREATE ROLE IF NOT EXISTS {role}').collect()
        session.sql(f'GRANT ROLE {role} TO ROLE {cfg.ROLE}').collect()
    print(f'Base objects ready: {cfg.DATABASE}, {cfg.WAREHOUSE}, roles')


def get_feature_store(session, create=False):
    from snowflake.ml.feature_store import CreationMode, FeatureStore

    return FeatureStore(
        session=session,
        database=cfg.DATABASE,
        name=cfg.FEATURE_SCHEMA,
        default_warehouse=cfg.WAREHOUSE,
        creation_mode=CreationMode.CREATE_IF_NOT_EXIST if create else CreationMode.FAIL_IF_NOT_EXIST,
    )


def ensure_online_service(session, fs, timeout_min=30):
    from snowflake.ml.feature_store import online_service

    session.sql('ALTER SESSION SET STATEMENT_TIMEOUT_IN_SECONDS = 3600').collect()
    status = fs.get_online_service_status()
    if status.status.upper() == 'NOT_FOUND':
        print(f'Creating online service (size {cfg.ONLINE_SIZE}) ...')
        fs.create_online_service(cfg.PRODUCER_ROLE, cfg.CONSUMER_ROLE, size=cfg.ONLINE_SIZE)

    deadline = time.time() + timeout_min * 60
    while True:
        status = fs.get_online_service_status()
        state = status.status.upper()
        print(f'  {time.strftime("%H:%M:%S")} online service: {state} {status.message or ""}', flush=True)
        if state == 'RUNNING' and online_service.endpoint_url(status, 'query'):
            break
        if state == 'NOT_FOUND':
            raise RuntimeError('Online service not found after create')
        if time.time() > deadline:
            raise TimeoutError(f'Online service not RUNNING after {timeout_min} min: {state}')
        time.sleep(30)
    print('Online service RUNNING')
    print('  query  :', online_service.endpoint_url(status, 'query'))
    print('  ingest :', online_service.endpoint_url(status, 'ingest'))
    return status


if __name__ == '__main__':
    session = cfg.get_session()
    create_base_objects(session)
    fs = get_feature_store(session, create=True)
    ensure_online_service(session, fs)
