#!/usr/bin/env bash
# One Agent, Every Department: setup, run and teardown in one script.
#
#   ./demo.sh setup -c <conn> [--skip-sql]
#                        uv env, lab/bootstrap.sql + lab/setup.sql, persona key pairs, .env
#   ./demo.sh build [--yes]       run the lab notebook headless and print its CHECK lines
#   ./demo.sh record [--yes] [--only <id>] [--enrich]
#                        run every replay scenario through the agent as its persona
#                        and write report/data.js (--enrich adds ACCESS_HISTORY later)
#   ./demo.sh live [--port 8765]  serve the report with live runs against the agent
#   ./demo.sh report              print the report path (open it in a browser)
#   ./demo.sh ask <persona> [--via rest|mcp] [--agent main|direct] "<question>"
#                        one question as fiona|omar|sofia|dana|casey|app_svc
#   ./demo.sh keys                re-register (or create) the persona key pairs
#   ./demo.sh notebook            open the lab notebook in JupyterLab
#   ./demo.sh sql <file>          run another SQL file with the saved connection
#   ./demo.sh teardown [--yes]    drop everything (lab/cleanup.sql), keys and .env
#
# Under an agent (Cortex Code), in CI, or without a terminal, nothing prompts:
# pass -c for setup and --yes for build, record and teardown. A missing answer
# stops with a message saying which flag to add.
#
# Auth: your connection is an OAuth connection with a refresh token (see
# README). Personas sign in with key-pair JWTs that this script generates under
# ~/.snowflake/keys (mode 600) and never prints. No programmatic access tokens.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$HERE/.env"
NOTEBOOK="lab/agent-rbac-lab.ipynb"
KEY_DIR="$HOME/.snowflake/keys"
PERSONAS="FIONA OMAR SOFIA DANA CASEY APP_SVC"
cd "$HERE"

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die()  { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,27p' "$HERE/demo.sh"; }

# Prompt a person at a terminal; otherwise stop and name the flag that answers it.
#   ask <var> <prompt> <flag-hint>
ask() {
  [[ -t 0 && -z "${COCO_AGENT:-}" && -z "${CI:-}" ]] || die "$3"
  read -rp "$2" "$1"
}

run() { uv run --project "$HERE" --frozen "$@"; }
sf()  { run snow sql -c "$CONN" "$@"; }

# Run a SQL file quietly: its statement echo goes to .logs/<file>.log, and the
# tail is shown only if it fails. DEMO_VERBOSE=1 streams it instead.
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

need_uv() {
  command -v uv >/dev/null || die "uv not found. Install: brew install uv (or curl -LsSf https://astral.sh/uv/install.sh | sh)"
}

load_env() {
  [[ -f "$ENV_FILE" ]] || die "No .env yet. Run ./demo.sh setup -c <connection> first."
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

# The lab's Python (recorder, notebook) opens its own session from the same
# connection entry. An oauth_authorization_code connection needs an explicit
# oauth_client_id for the Python connector; check that before going further.
check_python_connection() {
  run python - "$CONN" <<'PY' || die "Python could not connect with '$CONN'. For OAuth connections add oauth_client_id = \"LOCAL_APPLICATION\" to the entry (see README, Connection)."
import sys, snowflake.connector
c = snowflake.connector.connect(connection_name=sys.argv[1])
c.cursor().execute("SELECT 1").fetchone()
c.close()
PY
}

#   ensure_key <user> <key-file>
ensure_key() {
  local user="$1" key="$2" pub
  mkdir -p "$KEY_DIR" && chmod 700 "$KEY_DIR" 2>/dev/null || true
  if [[ ! -s "$key" ]]; then
    ( umask 077; openssl genrsa 2048 2>/dev/null | openssl pkcs8 -topk8 -inform PEM -out "$key" -nocrypt ) \
      || die "Could not generate $key."
  fi
  pub="$(openssl rsa -in "$key" -pubout 2>/dev/null | grep -v '^-----' | tr -d '\n')"
  [[ -n "$pub" ]] || die "Could not read the public key of $key."
  sf -q "USE ROLE USERADMIN; ALTER USER \"$user\" SET RSA_PUBLIC_KEY = '$pub'" >/dev/null \
    || die "Could not register the public key on $user."
  echo "  $user <- ${key/#$HOME/~}"
}

register_keys() {
  local p
  for p in $PERSONAS; do ensure_key "BASINVIEW_$p" "$KEY_DIR/basinview_$(echo "$p" | tr '[:upper:]' '[:lower:]').p8"; done
}

confirm() {  # confirm <yes-flag> <prompt> <hint>
  local ok=""
  [[ "$1" -eq 1 ]] && return 0
  ask ok "$2 [y/N] " "$3"
  [[ "$ok" =~ ^[Yy]$ ]] || exit 0
}

cmd_setup() {
  local skip_sql=0
  CONN=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -c|--connection) CONN="$2"; shift 2 ;;
      --skip-sql)      skip_sql=1; shift ;;
      *) die "Unknown option for setup: $1" ;;
    esac
  done

  step "Installing the Python environment (uv sync)"
  uv sync --project "$HERE" --frozen
  pick_connection
  check_python_connection

  step "Checking the account behind '$CONN'"
  local sf_user sf_account acct_name
  IFS=, read -r sf_user sf_account acct_name < <(sf --format csv -q \
    "SELECT CURRENT_USER(), CURRENT_ORGANIZATION_NAME()||'-'||CURRENT_ACCOUNT_NAME(), CURRENT_ACCOUNT_NAME()" | tail -n 1)
  [[ -n "${sf_user:-}" ]] || die "Could not read the current user from connection '$CONN'."
  echo "  $sf_user on $sf_account"

  if [[ $skip_sql -eq 0 ]]; then
    step "Account-level objects: roles, warehouse, databases, persona users (lab/bootstrap.sql)"
    sql_file lab/bootstrap.sql
    step "Layers, policies, semantic views, agents, MCP server (lab/setup.sql)"
    sql_file lab/setup.sql
  fi

  step "Persona key pairs (private keys stay in ${KEY_DIR/#$HOME/~})"
  register_keys

  step "Writing .env"
  ( umask 077
    printf '# Written by ./demo.sh setup. demo.sh loads this before every command.\nSNOWFLAKE_DEFAULT_CONNECTION_NAME=%s\nSNOWFLAKE_ACCOUNT=%s\nDEMO_EXPECTED_ACCOUNT=%s\nBASINVIEW_KEY_DIR=%s\n' \
      "$CONN" "$sf_account" "$acct_name" "$KEY_DIR" > "$ENV_FILE" )

  step "Done"
  cat <<EOF
Next:
  ./demo.sh build --yes     # lab notebook, headless, prints CHECK lines
  ./demo.sh record --yes    # replay scenarios -> report/data.js
  ./demo.sh live            # report with live runs at http://127.0.0.1:8765
Teardown: ./demo.sh teardown --yes
EOF
}

cmd_build() {
  local yes=0
  while [[ $# -gt 0 ]]; do
    case "$1" in -y|--yes) yes=1; shift ;; *) die "Unknown option for build: $1" ;; esac
  done
  confirm $yes "Run $NOTEBOOK on '$CONN' (queries as each persona, runs the agent)?" \
    "Build runs $NOTEBOOK on '$CONN' as each persona and calls the agent. Pass --yes to confirm."
  mkdir -p "$HERE/.logs"
  step "Running $NOTEBOOK (outputs saved into the notebook; log in .logs/build.log)"
  if run jupyter nbconvert --to notebook --execute --inplace \
       --ExecutePreprocessor.timeout=1800 --ExecutePreprocessor.kernel_name=python3 \
       "$NOTEBOOK" > "$HERE/.logs/build.log" 2>&1; then
    run python - "$NOTEBOOK" <<'PY'
import json, sys
nb = json.load(open(sys.argv[1]))
for c in nb["cells"]:
    for o in c.get("outputs", []):
        text = "".join(o.get("text", "")) if o.get("output_type") == "stream" else ""
        for line in text.splitlines():
            if line.startswith("CHECK "):
                print("  " + line[:220])
PY
  else
    tail -n 40 "$HERE/.logs/build.log" >&2
    die "Notebook run failed; see .logs/build.log and the failing cell's output in $NOTEBOOK"
  fi
}

cmd_record() {
  local yes=0 args=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes) yes=1; shift ;;
      --only)   args+=(--only "$2"); shift 2 ;;
      --enrich) args+=(--enrich); yes=1; shift ;;
      *) die "Unknown option for record: $1" ;;
    esac
  done
  confirm $yes "Run every replay scenario through the agent on '$CONN'?" \
    "Record runs each scenario through the agent as its persona (agent credits). Pass --yes to confirm."
  step "Recording scenarios (lab/record.py)"
  run python lab/record.py ${args[@]+"${args[@]}"}
}

cmd_teardown() {
  local yes=0
  CONN=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -c|--connection) CONN="$2"; shift 2 ;;
      -y|--yes)        yes=1; shift ;;
      *) die "Unknown option for teardown: $1" ;;
    esac
  done
  if [[ -z "$CONN" && -f "$ENV_FILE" ]]; then load_env; fi
  pick_connection
  confirm $yes "Drop the BASINVIEW_* databases, roles, users and warehouse on '$CONN'?" \
    "Teardown drops the BASINVIEW_* databases, roles, users and warehouse on '$CONN'. Pass --yes to confirm."
  step "Running lab/cleanup.sql"; sql_file lab/cleanup.sql
  rm -f "$KEY_DIR"/basinview_*.p8 "$ENV_FILE"
  echo "Teardown complete (persona keys and .env removed)."
}

[[ $# -gt 0 ]] || { usage; exit 1; }
sub="$1"; shift
case "$sub" in
  -h|--help|help) usage ;;
  setup)    need_uv; cmd_setup "$@" ;;
  build)    need_uv; load_env; cmd_build "$@" ;;
  record)   need_uv; load_env; cmd_record "$@" ;;
  live)     need_uv; load_env; run python lab/live_server.py "$@" ;;
  report)   echo "$HERE/report/index.html" ;;
  ask)      need_uv; load_env; run python lab/ask.py "$@" ;;
  keys)     need_uv; load_env; register_keys ;;
  notebook) need_uv; load_env; run jupyter lab "$NOTEBOOK" "$@" ;;
  sql)      need_uv; load_env; [[ -n "${1:-}" ]] || die "Usage: ./demo.sh sql <file>"; sf -f "$@" ;;
  teardown) need_uv; cmd_teardown "$@" ;;
  *) usage; die "Unknown command: $sub" ;;
esac
