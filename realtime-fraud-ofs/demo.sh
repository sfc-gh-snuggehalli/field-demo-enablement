#!/usr/bin/env bash
# Real-time fraud detection on the Online Feature Store: setup, run and teardown in one script.
#
#   ./demo.sh setup [-c <conn>] [-p <pat-file> | --create-pat]
#                        Python env (uv), app deps (npm), your PAT, .env, then the database,
#                        warehouse, roles and the online service (source_ofs/setup_infra.py)
#   ./demo.sh build [--yes] [00|01|02|03|04|05]
#                        run the notebooks headless (outputs saved in place) and print their
#                        CHECK lines: data, feature views, V1/V2 training jobs, SPCS services,
#                        Gateway canary, monitors, in-region benchmark (about 25 minutes for all)
#   ./demo.sh score [-c CUST_ID] [--suspicious] [--ingest]
#                        one decision from this machine: online features -> Gateway -> verdict
#   ./demo.sh app [--port N]     the Fraud Command Center at http://localhost:3417 (default)
#   ./demo.sh smoke [--url U]    start the app on its own port (or check a deployed URL) and call
#                        every API route (scripts/smoke_app.py)
#   ./demo.sh deploy [--yes]     the app on Snowflake App Runtime: service user, PAT secret, egress and
#                        network policy (scripts/app_runtime_access.sql), snow app deploy, then a
#                        smoke test of the deployed URL
#   ./demo.sh refresh [--hours N]  append recent traffic so the 1h / 24h windows reflect now
#   ./demo.sh suspend    suspend services, monitors, feature-view refreshes, pools and warehouse
#   ./demo.sh resume     bring them back (allow about 5 minutes), then run ./demo.sh refresh
#   ./demo.sh notebook   open the notebooks in JupyterLab
#   ./demo.sh pat        reissue the demo PATs, yours and the deployed app's (they last 7 days)
#   ./demo.sh teardown --light [--yes]   park the demo for weeks: suspend (as above), then drop the
#                        online service and its feature views, the one thing that bills while
#                        suspended. Data, models, services, Gateway, monitors, app and PATs stay.
#   ./demo.sh restore    bring a light teardown back (about 15 minutes): reissue PATs if due, recreate
#                        the online service, resume, re-register feature views (notebook 01),
#                        refresh the app's egress, refresh traffic, score one decision
#   ./demo.sh teardown [-c <conn>] [--yes]   full teardown: drop the online service, then everything
#                        else including the deployed app (scripts/teardown.sql); revoke the demo PAT,
#                        delete the PAT files and .env. The next run is setup + build (~35 minutes)
#
# Under an agent (Cortex Code), in CI, or without a terminal, nothing prompts: pass -c, plus -p or
# --create-pat if there is no PAT file yet, and --yes for build, deploy and teardown.
#
# Requires uv (https://docs.astral.sh/uv/) and Node >= 22 for the app. The connection's user needs
# ACCOUNTADMIN (the demo objects are owned by it), on a network the account's policy allows for PATs.
set -euo pipefail

# --- Module config -------------------------------------------------------
DATABASE="FRAUD_OFS_DEMO_DB"
PAT_NAME="FRAUD_OFS_DEMO_PAT"
PAT_ROLE="ACCOUNTADMIN"
DEFAULT_PAT_FILE="$HOME/.snowflake/fraud_ofs_pat"
# The deployed app's identity (scripts/app_runtime_access.sql) and its PAT, kept in a Snowflake secret.
APP_FQN="$DATABASE.APP.FRAUD_COMMAND_CENTER"
APP_USER="FRAUD_CC_SVC"
APP_ROLE="FRAUD_CC_RUNTIME"
APP_PAT_NAME="FRAUD_CC_PAT"
APP_PAT_FILE="$HOME/.snowflake/fraud_cc_svc.pat"
APP_SECRET="$DATABASE.APP.FRAUD_CC_PAT_SECRET"
NOTEBOOKS=(notebooks_ofs/00_setup_ofs.ipynb notebooks_ofs/01_features_ofs.ipynb
           notebooks_ofs/02_train_ofs.ipynb notebooks_ofs/03_deploy_gateway_ofs.ipynb
           notebooks_ofs/04_monitor_ofs.ipynb notebooks_ofs/05_simulator_ofs.ipynb)
# -------------------------------------------------------------------------

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$HERE/.env"
cd "$HERE"

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33mWARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,38p' "$HERE/demo.sh"; }

# Prompt a person at a terminal; otherwise stop and name the flag that answers it.
# Agent shells (Cortex Code sets COCO_AGENT) and CI can have a TTY nobody types in.
#   ask <var> <prompt> <flag-hint>
ask() {
  [[ -t 0 && -z "${COCO_AGENT:-}" && -z "${CI:-}" ]] || die "$3"
  read -rp "$2" "$1"
}

run() { uv run --project "$HERE" --frozen "$@"; }
sf()  { run snow sql -c "$CONN" "$@"; }

# Run a SQL file quietly: output goes to .logs/<file>.log, its tail is shown only on failure.
sql_file() {
  local file="$1" log; shift
  if [[ -n "${DEMO_VERBOSE:-}" ]]; then sf -f "$file" "$@"; return; fi
  mkdir -p "$HERE/.logs"; log="$HERE/.logs/$(basename "$file" .sql).log"
  if sf -f "$file" "$@" > "$log" 2>&1; then
    echo "  ok (output in ${log#"$HERE/"})"
  else
    tail -n 40 "$log" >&2
    die "$(basename "$file") failed; full output in $log"
  fi
}

need_uv() { command -v uv >/dev/null || die "uv not found. Install: brew install uv (or curl -LsSf https://astral.sh/uv/install.sh | sh)"; }
need_node() {
  command -v node >/dev/null || die "Node >= 22 is required for the app (brew install node)."
  node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 22 ? 0 : 1)' \
    || die "Node $(node -v) is too old; the app needs >= 22."
}

load_env() {
  [[ -f "$ENV_FILE" ]] || die "No .env yet. Run ./demo.sh setup first."
  set -a; source "$ENV_FILE"; set +a
  CONN="${SNOWFLAKE_DEFAULT_CONNECTION_NAME:-}"
}

pick_connection() {
  if [[ -z "$CONN" ]]; then
    echo "Snowflake CLI connections:"; run snow connection list 2>/dev/null || true
    ask CONN "Connection name to use: " "Pass -c <connection>, one of the connections listed above."
  fi
  [[ -n "$CONN" ]] || die "A Snowflake CLI connection name is required."
  run snow connection test -c "$CONN" >/dev/null || die "Connection '$CONN' failed 'snow connection test'."
}

# Reads `snow sql --format json` on stdin; prints "<status> <expiry>" for the named PAT
# ("NONE -" if absent). With a file argument it also writes token_secret there (mode 600).
PAT_PY='
import json, os, sys
from datetime import datetime
def rows(x):
    if isinstance(x, dict): yield x
    elif isinstance(x, list):
        for y in x: yield from rows(y)
try: out = list(rows(json.load(sys.stdin)))
except ValueError: sys.exit("snow sql returned no JSON; see its error above")
if len(sys.argv) > 2:
    secret = next((r["token_secret"] for r in out if r.get("token_secret")), "")
    if not secret: sys.exit("no token_secret in the output")
    fd = os.open(sys.argv[2], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f: f.write(secret + "\n")
pat = next((r for r in out if str(r.get("name", "")).upper() == sys.argv[1].upper()), None)
if pat is None: print("NONE -")
else: print(pat["status"], int(datetime.fromisoformat(pat["expires_at"]).timestamp()))'

#   pat_status <user> <token-name>
pat_status() {
  sf --format json -q "USE ROLE ACCOUNTADMIN; SHOW USER PROGRAMMATIC ACCESS TOKENS FOR USER \"$1\"" \
    | run python -c "$PAT_PY" "$2"
}

# Create a PAT, or rotate it if active, and save its secret. Prints the new expiry (epoch seconds).
# A PAT restricted to a role other than ACCOUNTADMIN must be issued from a session in that role, so
# with <run-as-role> the statement runs there, holding MODIFY PROGRAMMATIC AUTHENTICATION METHODS on
# the user only for that statement.
#   issue_pat <user> <token-name> <role-restriction> <file> [<run-as-role>]
issue_pat() {
  local user="$1" name="$2" role="$3" file="$4" as="${5:-}" status add stmt info grant=""
  status="$(pat_status "$user" "$name")" || die "Could not list the PATs of $user."
  add="ALTER USER \"$user\" ADD PROGRAMMATIC ACCESS TOKEN $name ROLE_RESTRICTION = '$role' DAYS_TO_EXPIRY = 7"
  case "${status%% *}" in
    NONE)   stmt="$add" ;;
    # The old token stays valid for an hour, so a running app (which re-reads its PAT every 5
    # minutes) never sees a dead token mid-demo.
    ACTIVE) stmt="ALTER USER \"$user\" ROTATE PROGRAMMATIC ACCESS TOKEN $name EXPIRE_ROTATED_TOKEN_AFTER_HOURS = 1" ;;
    *)      stmt="ALTER USER \"$user\" REMOVE PROGRAMMATIC ACCESS TOKEN $name; $add" ;;
  esac
  if [[ -n "$as" ]]; then
    grant="ON USER \"$user\" TO ROLE $as"
    stmt="GRANT MODIFY PROGRAMMATIC AUTHENTICATION METHODS $grant; USE ROLE $as; $stmt"
  fi
  mkdir -p "$(dirname "$file")" || die "Could not create $(dirname "$file")."
  local rc=0
  sf --format json -q "USE ROLE ACCOUNTADMIN; $stmt" | run python -c "$PAT_PY" "$name" "$file" >/dev/null || rc=1
  [[ -n "$grant" ]] && sf -q "USE ROLE ACCOUNTADMIN; REVOKE MODIFY PROGRAMMATIC AUTHENTICATION METHODS ${grant/TO ROLE/FROM ROLE}" >/dev/null 2>&1
  (( rc == 0 )) || die "Could not create a PAT for $user."
  chmod 600 "$file"
  info="$(pat_status "$user" "$name")" || die "Saved the PAT to $file, but could not read its expiry."
  [[ "${info##* }" =~ ^[0-9]+$ ]] || die "Saved the PAT to $file, but SHOW lists no $name for $user."
  echo "${info##* }"
}

fmt_time() { date -r "$1" '+%Y-%m-%d %H:%M %Z' 2>/dev/null || date -d "@$1" '+%Y-%m-%d %H:%M %Z'; }

#   check_pat <expiry> <description>
check_pat() {
  [[ "${1:-}" =~ ^[0-9]+$ ]] || return 0
  local left=$(( $1 - $(date +%s) ))
  (( left > 0 )) || die "$2 expired on $(fmt_time "$1"). Run ./demo.sh pat to reissue it."
  (( left > 86400 )) || warn "$2 expires on $(fmt_time "$1"). Run ./demo.sh pat to reissue it."
}
need_pat() { check_pat "${PAT_EXPIRES_AT:-}" "Your PAT (${SNOWFLAKE_PAT_FILE:-})"; }

write_env() {
  ( umask 077
    cat > "$ENV_FILE" <<EOF
# Written by ./demo.sh setup. demo.sh loads this before every command.
SNOWFLAKE_DEFAULT_CONNECTION_NAME=$CONN
FRAUD_OFS_CONNECTION=$CONN
SNOWFLAKE_ACCOUNT=$SF_ACCOUNT
SNOWFLAKE_USER=$SF_USER
DEMO_EXPECTED_ACCOUNT=$ACCT_NAME
SNOWFLAKE_PAT_FILE=$PAT_FILE
PAT_EXPIRES_AT=${PAT_EXPIRES_AT:-}
EOF
  )
}

# Sign in the way the notebooks, simulator and app do (PAT, role ACCOUNTADMIN). A PAT is refused
# from a network the user's network policy does not allow, so this fails fast with that hint.
check_pat_login() {
  run python - <<'PY' || die "Your PAT was refused. Connect to a network the account's network policy allows (VPN on the SE demo accounts), then re-run."
import sys
sys.path.insert(0, 'source_ofs')
import demo_config as cfg
session = cfg.get_session()
user, role = session.sql('SELECT CURRENT_USER(), CURRENT_ROLE()').collect()[0]
cfg.check_account(session)
print(f'  PAT sign-in ok: {user} as {role}')
PY
}

cmd_setup() {
  local pat_arg="" create_pat=0 status ok
  CONN="" PAT_EXPIRES_AT=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -c|--connection) CONN="$2"; shift 2 ;;
      -p|--pat-file)   pat_arg="$2"; shift 2 ;;
      --create-pat)    create_pat=1; shift ;;
      *) die "Unknown option for setup: $1" ;;
    esac
  done

  step "Installing the Python environment (uv sync) and the app (npm ci)"
  uv sync --project "$HERE" --frozen
  if command -v node >/dev/null; then need_node; (cd app && npm ci --include=dev --no-audit --no-fund >/dev/null) && echo "  app deps ok"
  else warn "Node not found: the app needs Node >= 22 (everything else works without it)."; fi
  pick_connection

  step "Checking the account behind '$CONN'"
  IFS=, read -r SF_USER SF_ACCOUNT ACCT_NAME < <(sf --format csv -q \
    "SELECT CURRENT_USER(), CURRENT_ORGANIZATION_NAME()||'-'||CURRENT_ACCOUNT_NAME(), CURRENT_ACCOUNT_NAME()" | tail -n 1)
  [[ -n "${SF_USER:-}" ]] || die "Could not read the current user from connection '$CONN'."
  echo "  $SF_USER on $SF_ACCOUNT"

  step "Programmatic access token (the Online Feature Store REST APIs and the Gateway need one)"
  PAT_FILE="${pat_arg:-$DEFAULT_PAT_FILE}"; PAT_FILE="${PAT_FILE/#\~/$HOME}"
  if [[ -s "$PAT_FILE" ]]; then
    echo "  using your PAT at $PAT_FILE"
    if [[ "$PAT_FILE" == "$DEFAULT_PAT_FILE" ]]; then
      status="$(pat_status "$SF_USER" "$PAT_NAME")" || die "Could not list the PATs of $SF_USER."
      if [[ "${status%% *}" == ACTIVE ]]; then PAT_EXPIRES_AT="${status##* }"
      else
        warn "$SF_USER has no active $PAT_NAME, so $PAT_FILE is stale; issuing a new one."
        PAT_EXPIRES_AT="$(issue_pat "$SF_USER" "$PAT_NAME" "$PAT_ROLE" "$PAT_FILE")" || exit 1
      fi
    fi
  else
    if [[ $create_pat -eq 0 ]]; then
      ask ok "No PAT at $PAT_FILE. Create one for $SF_USER ($PAT_ROLE, 7 days)? [Y/n] " \
        "No PAT at $PAT_FILE. Pass -p <pat-file>, or --create-pat to create one for $SF_USER ($PAT_ROLE, 7 days)."
      [[ "$ok" =~ ^[Nn]$ ]] && die "The demo needs a PAT. Save one to $PAT_FILE or pass -p <file>."
    fi
    PAT_EXPIRES_AT="$(issue_pat "$SF_USER" "$PAT_NAME" "$PAT_ROLE" "$PAT_FILE")" || exit 1
    echo "  saved your PAT to $PAT_FILE"
  fi
  [[ -n "$PAT_EXPIRES_AT" ]] && echo "  expires $(fmt_time "$PAT_EXPIRES_AT")"

  step "Writing .env"
  write_env; echo "  wrote $ENV_FILE"
  load_env
  check_pat_login

  step "Database, warehouse, roles and the online service (source_ofs/setup_infra.py; ~10 min the first time)"
  run python source_ofs/setup_infra.py

  step "Done"
  cat <<EOF
The online service bills every hour it exists (it cannot be suspended); ./demo.sh teardown --light
drops it and keeps everything else, ./demo.sh teardown drops everything.
Next:
  ./demo.sh build --yes   # notebooks 00-05 headless: features, V1/V2, services, Gateway, monitors (~25 min)
  ./demo.sh score --suspicious
  ./demo.sh app           # Fraud Command Center at http://localhost:3417/?persona=deposits
Between demos: ./demo.sh teardown --light, then ./demo.sh restore. For good: ./demo.sh teardown
EOF
}

cmd_pat() {
  load_env
  SF_USER="$SNOWFLAKE_USER" SF_ACCOUNT="$SNOWFLAKE_ACCOUNT" ACCT_NAME="$DEMO_EXPECTED_ACCOUNT" PAT_FILE="$SNOWFLAKE_PAT_FILE"
  if [[ "$PAT_FILE" != "$DEFAULT_PAT_FILE" ]]; then
    warn "Your PAT at $PAT_FILE was passed with -p, so demo.sh leaves it alone."
  else
    step "Reissuing your PAT ($PAT_NAME)"
    PAT_EXPIRES_AT="$(issue_pat "$SF_USER" "$PAT_NAME" "$PAT_ROLE" "$PAT_FILE")" || exit 1
    write_env; echo "  saved to $PAT_FILE, expires $(fmt_time "$PAT_EXPIRES_AT"); updated .env"
  fi
  if user_exists "$APP_USER"; then
    step "Reissuing the deployed app's PAT (the running app picks it up within about 5 minutes)"
    app_pat
  fi
}

# Saved notebook outputs are shared with the repo: replace this account's identifiers (hostnames,
# account name) and your home directory with placeholders.
scrub_outputs() {
  run python - "$1" <<'PY'
import json, os, re, sys
path = sys.argv[1]
acct = os.environ.get("SNOWFLAKE_ACCOUNT", "")
subs = [(re.escape(os.path.expanduser("~")), "~")]
if acct:
    subs += [(re.escape(acct.lower().replace("_", "-")), "<org>-<account>"),
             (re.escape(acct), "<org>-<account>")]
if os.environ.get("DEMO_EXPECTED_ACCOUNT"):
    subs.append((re.escape(os.environ["DEMO_EXPECTED_ACCOUNT"]), "<account>"))
pat = [(re.compile(a, re.I), b) for a, b in subs]
def clean(s):
    for p, b in pat:
        s = p.sub(b, s)
    return s
nb = json.load(open(path))
for c in nb["cells"]:
    for o in c.get("outputs", []):
        if "text" in o:
            o["text"] = clean("".join(o["text"]))
        for k, v in list(o.get("data", {}).items()):
            o["data"][k] = clean("".join(v) if isinstance(v, list) else v) if isinstance(v, (str, list)) else v
        if "traceback" in o:
            o["traceback"] = [clean(t) for t in o["traceback"]]
with open(path, "w") as f:
    json.dump(nb, f, indent=1, ensure_ascii=False); f.write("\n")
PY
}

cmd_build() {
  local yes=0 ok="" nb picked=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes) yes=1; shift ;;
      00|01|02|03|04|05) picked+=(notebooks_ofs/"$1"_*.ipynb); shift ;;
      *) die "Unknown option for build: $1 (use --yes and optionally 00 to 05)" ;;
    esac
  done
  [[ ${#picked[@]} -gt 0 ]] || picked=("${NOTEBOOKS[@]}")
  if [[ $yes -eq 0 ]]; then
    ask ok "Run ${#picked[@]} notebook(s) on '$CONN' (ML Jobs, two SPCS services, a Gateway and monitors; about 25 minutes for all)? [y/N] " \
      "Build runs ${#picked[@]} notebook(s) on '$CONN': ML Jobs, two SPCS services, a Gateway and monitors (credits; about 25 minutes for all six). Pass --yes to confirm."
    [[ "$ok" =~ ^[Yy]$ ]] || exit 0
  fi
  need_pat
  mkdir -p "$HERE/.logs"
  for nb in "${picked[@]}"; do
    local log="$HERE/.logs/build-$(basename "$nb" .ipynb).log" t0=$SECONDS
    step "Running $nb (outputs saved into the notebook; log in .logs/$(basename "$log"))"
    if run jupyter nbconvert --to notebook --execute --inplace \
         --ExecutePreprocessor.timeout=3600 --ExecutePreprocessor.kernel_name=python3 \
         "$nb" > "$log" 2>&1; then
      scrub_outputs "$nb"
      run python - "$nb" <<'PY'
import json, sys
nb = json.load(open(sys.argv[1]))
for c in nb["cells"]:
    for o in c.get("outputs", []):
        text = "".join(o.get("text", "")) if o.get("output_type") == "stream" else ""
        for line in text.splitlines():
            if line.startswith("CHECK"):
                print("  " + line[:220])
PY
      echo "  done in $(( (SECONDS - t0) / 60 )) min"
    else
      tail -n 40 "$log" >&2
      die "$nb failed; see .logs/$(basename "$log") and the failing cell's output in the notebook"
    fi
  done
}

# --- Snowflake App Runtime ----------------------------------------------------------------------

# "<status> <url>" of the deployed app, or "NONE -" when it does not exist.
app_status() {
  sf --format json -q "USE ROLE ACCOUNTADMIN; SHOW APPLICATION SERVICES LIKE 'FRAUD_COMMAND_CENTER' IN SCHEMA $DATABASE.APP" 2>/dev/null \
    | run python -c 'import json,sys
rows=[r for x in json.load(sys.stdin) for r in (x if isinstance(x,list) else [x]) if isinstance(r,dict) and r.get("name")]
print(" ".join([rows[0].get("status") or "UNKNOWN", rows[0].get("url") or "-"]) if rows else "NONE -")' 2>/dev/null || echo "NONE -"
}

user_exists() {
  sf --format json -q "USE ROLE ACCOUNTADMIN; SHOW USERS LIKE '$1'" 2>/dev/null | run python -c 'import json,sys
rows=[r for x in json.load(sys.stdin) for r in (x if isinstance(x,list) else [x]) if isinstance(r,dict) and r.get("name")]
sys.exit(0 if any(r["name"].upper()==sys.argv[1].upper() for r in rows) else 1)' "$1" 2>/dev/null
}

# Reissue the app user's PAT and write it into the secret the app mounts. The PAT goes in on stdin,
# never on the command line or stdout; App Runtime refreshes the mounted file, and the app re-reads it.
app_pat() {
  local exp pat
  exp="$(issue_pat "$APP_USER" "$APP_PAT_NAME" "$APP_ROLE" "$APP_PAT_FILE" "$APP_ROLE")" || exit 1
  pat="$(tr -d '\r\n' < "$APP_PAT_FILE")"
  [[ "$pat" =~ ^[A-Za-z0-9._=-]+$ ]] || die "The app PAT has unexpected characters; $APP_SECRET not updated."
  sf -i >/dev/null <<EOSQL || die "Could not write the PAT into $APP_SECRET."
USE ROLE ACCOUNTADMIN;
ALTER SECRET $APP_SECRET SET SECRET_STRING = '$pat';
EOSQL
  echo "  $APP_USER PAT ($APP_ROLE, expires $(fmt_time "$exp")) -> secret $APP_SECRET"
}

cmd_deploy() {
  local yes=0 ok="" st url t0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes) yes=1; shift ;;
      *) die "Unknown option for deploy: $1" ;;
    esac
  done
  sf -q "USE ROLE ACCOUNTADMIN; DESCRIBE GATEWAY $DATABASE.ML_PIPELINE.FRAUD_OFS_GATEWAY" >/dev/null 2>&1 \
    || die "No Gateway yet: run ./demo.sh build --yes first (notebook 03 creates it)."
  if [[ $yes -eq 0 ]]; then
    ask ok "Deploy $APP_FQN to App Runtime on '$CONN' (creates user $APP_USER, role $APP_ROLE, network policy FRAUD_CC_SVC_POLICY, integration FRAUD_CC_EAI)? [y/N] " \
      "Deploy creates the service user $APP_USER, role $APP_ROLE, network policy FRAUD_CC_SVC_POLICY, integration FRAUD_CC_EAI and the application service $APP_FQN on '$CONN'. Pass --yes to confirm."
    [[ "$ok" =~ ^[Yy]$ ]] || exit 0
  fi
  need_pat
  step "Identity, egress and network policy for the app (scripts/app_runtime_access.sql)"
  sql_file scripts/app_runtime_access.sql
  step "The app's PAT, stored in a Snowflake secret"
  app_pat
  step "snow app deploy (build and start on serverless compute; usually 3-10 min; log in .logs/app-deploy.log)"
  t0=$SECONDS
  mkdir -p "$HERE/.logs"
  if ! run snow app deploy --project "$HERE/app" -c "$CONN" --role ACCOUNTADMIN --verbose > "$HERE/.logs/app-deploy.log" 2>&1; then
    tail -n 40 "$HERE/.logs/app-deploy.log" >&2
    die "snow app deploy failed; full output in .logs/app-deploy.log"
  fi
  echo "  deployed in $(( (SECONDS - t0) / 60 )) min"
  step "Waiting for $APP_FQN to report RUNNING"
  for _ in $(seq 1 30); do
    read -r st url < <(app_status)
    [[ "$st" == RUNNING && "$url" != - ]] && break
    echo "  $(date +%H:%M:%S) $st"
    sleep 15
  done
  [[ "$st" == RUNNING ]] || die "$APP_FQN is $st after 7 minutes; see: snow app events --project app -c $CONN"
  [[ "$url" == http* ]] || url="https://$url"
  echo "  RUNNING at $url"
  step "Smoke test of the deployed app (every API route, with your PAT)"
  run python scripts/smoke_app.py --url "$url"
  echo "Fraud Command Center: $url/?persona=deposits"
}

# Light teardown: everything that bills stops, everything slow to rebuild (data, trained models,
# services, Gateway, monitors, the deployed app and its identity, PATs, .env) stays. Dropping the
# online service deletes the feature views and stream source; restore re-registers them.
cmd_teardown_light() {
  local yes="$1" ok=""
  if [[ $yes -eq 0 ]]; then
    ask ok "Suspend the demo and drop the online service and its feature views on '$CONN' (data, models, Gateway and app stay)? [y/N] " \
      "Light teardown suspends the demo and drops the online service and its feature views on '$CONN'. Pass --yes to confirm."
    [[ "$ok" =~ ^[Yy]$ ]] || exit 0
  fi
  export FRAUD_OFS_CONNECTION="$CONN"
  step "Suspending (scripts/suspend.sql)"; sql_file scripts/suspend.sql
  step "Dropping the online service and its feature views (source_ofs/setup_infra.py --drop-online-service)"
  run python source_ofs/setup_infra.py --drop-online-service \
    || die "Could not drop the online service. Fix the error above and re-run, or drop it in Snowsight (AI & ML > Features)."
  cat <<EOF
Light teardown complete. Nothing bills hourly now except the app while someone uses it (it idles
out after an hour); storage bills at storage rates.
Bring it back: ./demo.sh restore (about 15 minutes). Remove everything: ./demo.sh teardown --yes
EOF
}

cmd_restore() {
  local left
  if [[ "${PAT_EXPIRES_AT:-}" =~ ^[0-9]+$ ]]; then
    left=$(( PAT_EXPIRES_AT - $(date +%s) ))
    if (( left < 86400 )); then
      step "Your PAT expires within a day (or has expired): reissuing it and the app's"
      cmd_pat; load_env
    fi
  fi
  need_pat
  export FRAUD_OFS_CONNECTION="$CONN"
  step "Online service (source_ofs/setup_infra.py; ~10 min when it has to be created)"
  run python source_ofs/setup_infra.py
  step "Resuming pools, services, monitors and refreshes (scripts/resume.sql)"; sql_file scripts/resume.sql
  step "Re-registering the feature views and stream source (notebook 01)"
  cmd_build --yes 01
  if user_exists "$APP_USER"; then
    # The recreated online service has new hostnames; the app's egress rule is built from them.
    step "Pointing the deployed app's egress at the new online service (scripts/app_runtime_access.sql)"
    sql_file scripts/app_runtime_access.sql
  fi
  step "Fresh traffic for the 1h / 24h windows (source_ofs/refresh_recent.py)"
  run python source_ofs/refresh_recent.py --hours 6
  step "One decision end to end: online features -> Gateway -> verdict"
  run python simulator_ofs/predict.py --suspicious
  cat <<EOF
Restored. Allow two minutes for the tiled view to pick up the new traffic, then:
  ./demo.sh smoke              # or: ./demo.sh smoke --url <deployed app URL>
  ./demo.sh app
EOF
}

cmd_teardown() {
  local yes=0 ok="" status light=0
  CONN=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -c|--connection) CONN="$2"; shift 2 ;;
      -y|--yes)        yes=1; shift ;;
      --light)         light=1; shift ;;
      *) die "Unknown option for teardown: $1" ;;
    esac
  done
  if [[ -z "$CONN" && -f "$ENV_FILE" ]]; then load_env; fi
  pick_connection
  if [[ $light -eq 1 ]]; then cmd_teardown_light "$yes"; return; fi
  if [[ $yes -eq 0 ]]; then
    ask ok "Drop the online service, $DATABASE, its pools, warehouse, roles and the demo PAT on '$CONN'? [y/N] " \
      "Teardown drops the online service, $DATABASE and its account-level objects on '$CONN'. Pass --yes to confirm."
    [[ "$ok" =~ ^[Yy]$ ]] || exit 0
  fi
  export FRAUD_OFS_CONNECTION="$CONN"
  step "Dropping the online service (it needs the FEATURE_STORE schema, so it goes first)"
  run python source_ofs/setup_infra.py --drop-online-service \
    || die "Could not drop the online service; nothing else was dropped. Fix the error above and re-run, or drop it in Snowsight (AI & ML > Features)."
  step "Running scripts/teardown.sql"; sql_file scripts/teardown.sql
  step "Revoking the demo PAT and deleting local files"
  SF_USER="$(sf --format csv -q "SELECT CURRENT_USER()" | tail -n 1)"
  status="$(pat_status "$SF_USER" "$PAT_NAME")" || status="NONE -"
  if [[ "${status%% *}" != NONE ]]; then
    sf -q "USE ROLE ACCOUNTADMIN; ALTER USER \"$SF_USER\" REMOVE PROGRAMMATIC ACCESS TOKEN $PAT_NAME" >/dev/null \
      && echo "  removed PAT $PAT_NAME from $SF_USER"
  fi
  # Only the file demo.sh wrote; a PAT passed with -p is left alone.
  rm -f "$DEFAULT_PAT_FILE" "$APP_PAT_FILE" "$ENV_FILE"
  echo "Teardown complete."
}

[[ $# -gt 0 ]] || { usage; exit 1; }
sub="$1"; shift
case "$sub" in
  -h|--help|help) usage ;;
  setup)    need_uv; cmd_setup "$@" ;;
  build)    need_uv; load_env; cmd_build "$@" ;;
  score)    need_uv; load_env; need_pat; run python simulator_ofs/predict.py "$@" ;;
  app)      need_uv; need_node; load_env; need_pat
            port=3417; [[ "${1:-}" == "--port" ]] && port="$2"
            echo "Fraud Command Center: http://localhost:$port/?persona=deposits"
            cd app; exec npm run dev -- --port "$port" ;;
  smoke)    need_uv; need_node; load_env; need_pat; run python scripts/smoke_app.py "$@" ;;
  deploy)   need_uv; load_env; cmd_deploy "$@" ;;
  refresh)  need_uv; load_env; need_pat; run python source_ofs/refresh_recent.py "$@" ;;
  suspend)  need_uv; load_env; step "Suspending (scripts/suspend.sql)"; sql_file scripts/suspend.sql
            echo "The online service still bills hourly; ./demo.sh teardown --light drops it and keeps the rest." ;;
  resume)   need_uv; load_env; step "Resuming (scripts/resume.sql)"; sql_file scripts/resume.sql
            echo "Allow about 5 minutes for the services, then run ./demo.sh refresh." ;;
  notebook) need_uv; load_env; run jupyter lab notebooks_ofs/ "$@" ;;
  pat)      need_uv; cmd_pat "$@" ;;
  restore)  need_uv; load_env; cmd_restore ;;
  teardown) need_uv; cmd_teardown "$@" ;;
  *) usage; die "Unknown command: $sub" ;;
esac
