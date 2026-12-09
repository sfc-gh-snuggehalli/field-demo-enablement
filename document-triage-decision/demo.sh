#!/usr/bin/env bash
# Document Triage with Snowflake Decision: setup, run and teardown in one script.
#
#   ./demo.sh setup [-c <conn>]   Python env (uv), lab/setup.sql (objects + synthetic packets,
#                                 no AI credits), .env
#   ./demo.sh build [--yes]       run the lab notebook headless and print its CHECK lines
#                                 (about 5 AI credits: pipeline, baseline, bake-off, AGENTIC)
#   ./demo.sh notebook            open the lab notebook in JupyterLab
#   ./demo.sh reconcile           compare estimated vs billed credits (ACCOUNT_USAGE lags hours)
#   ./demo.sh sql <file>          run another SQL file with the saved connection
#   ./demo.sh teardown [-c <conn>] [--yes]
#                                 drop everything (lab/cleanup.sql)
#
# Under an agent (Cortex Code), in CI, or without a terminal, nothing prompts:
# pass -c for setup, and --yes for build and teardown. A missing answer stops
# with a message saying which flag to add.
#
# Requires uv (https://docs.astral.sh/uv/). uv installs Python, the lab
# dependencies and the Snowflake CLI into .venv.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$HERE/.env"
NOTEBOOK="lab/document-triage-decision-lab.ipynb"
cd "$HERE"

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die()  { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,20p' "$HERE/demo.sh"; }

# Prompt a person at a terminal; otherwise stop and name the flag that answers it.
# Agent shells (Cortex Code sets COCO_AGENT) and CI can have a TTY nobody types in.
#   ask <var> <prompt> <flag-hint>
ask() {
  [[ -t 0 && -z "${COCO_AGENT:-}" && -z "${CI:-}" ]] || die "$3"
  read -rp "$2" "$1"
}

run() { uv run --project "$HERE" --frozen "$@"; }
sf()  { run snow sql -c "$CONN" "$@"; }

# Run a SQL file quietly: its statement echo goes to .logs/<file>.log, and the
# tail is shown only if it fails. DEMO_VERBOSE=1 streams it instead.
#   sql_file <file> [snow sql args]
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

cmd_setup() {
  CONN=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -c|--connection) CONN="$2"; shift 2 ;;
      *) die "Unknown option for setup: $1" ;;
    esac
  done

  step "Installing the Python environment (uv sync)"
  uv sync --project "$HERE" --frozen
  pick_connection

  step "Checking the account behind '$CONN'"
  local sf_user sf_account acct_name
  IFS=, read -r sf_user sf_account acct_name < <(sf --format csv -q \
    "SELECT CURRENT_USER(), CURRENT_ORGANIZATION_NAME()||'-'||CURRENT_ACCOUNT_NAME(), CURRENT_ACCOUNT_NAME()" | tail -n 1)
  [[ -n "${sf_user:-}" ]] || die "Could not read the current user from connection '$CONN'."
  echo "  $sf_user on $sf_account"

  step "Checking Snowflake Decision prerequisites"
  local region
  region="$(sf --format csv -q "SHOW PARAMETERS LIKE 'CORTEX_ENABLED_CROSS_REGION' IN ACCOUNT" | tail -n 1 | cut -d, -f2)"
  case "$region" in
    *AWS_US*|*AWS_GLOBAL*|*ANY_REGION*) echo "  CORTEX_ENABLED_CROSS_REGION = $region" ;;
    *) echo "  CORTEX_ENABLED_CROSS_REGION = ${region:-unknown}: snowflake-decision needs AWS_US, AWS_GLOBAL or ANY_REGION."
       echo "  Setup continues; the notebook's Decision section will fail until an ACCOUNTADMIN sets it." ;;
  esac

  step "Creating objects and the synthetic loan packets (lab/setup.sql, about 2 minutes, no AI credits)"
  sql_file lab/setup.sql
  local counts
  counts="$(sf --format csv -q "SELECT (SELECT COUNT(*) FROM DOCUMENT_TRIAGE_DECISION_DEMO.RAW.PACKETS), (SELECT COUNT(*) FROM DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.GT_PAGES)" | tail -n 1)"
  echo "  packets, pages: $counts"

  step "Writing .env"
  ( umask 077
    printf '# Written by ./demo.sh setup. demo.sh loads this before every command.\nSNOWFLAKE_DEFAULT_CONNECTION_NAME=%s\nSNOWFLAKE_ACCOUNT=%s\nDEMO_EXPECTED_ACCOUNT=%s\n' \
      "$CONN" "$sf_account" "$acct_name" > "$ENV_FILE" )

  step "Done"
  cat <<EOF
Next:
  ./demo.sh build --yes   # run the whole lab headless (about 5 AI credits), print CHECK lines
  ./demo.sh notebook      # or walk through it interactively
Teardown: ./demo.sh teardown
EOF
}

cmd_build() {
  local yes=0 ok=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes) yes=1; shift ;;
      *) die "Unknown option for build: $1" ;;
    esac
  done
  if [[ $yes -eq 0 ]]; then
    ask ok "Run $NOTEBOOK on '$CONN' (pipeline tables, about 5 AI credits)? [y/N] " \
      "Build runs $NOTEBOOK on '$CONN': it creates the pipeline tables and makes about 5 AI credits of AI Function calls. Pass --yes to confirm."
    [[ "$ok" =~ ^[Yy]$ ]] || exit 0
  fi
  mkdir -p "$HERE/.logs"
  step "Running $NOTEBOOK (about 13 minutes; outputs saved into the notebook; log in .logs/build.log)"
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
                print("  " + line[:260])
PY
  else
    tail -n 40 "$HERE/.logs/build.log" >&2
    die "Notebook run failed; see .logs/build.log and the failing cell's output in $NOTEBOOK"
  fi
}

cmd_teardown() {
  local yes=0 ok=""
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
  if [[ $yes -eq 0 ]]; then
    ask ok "Drop DOCUMENT_TRIAGE_DECISION_DEMO and DOCUMENT_TRIAGE_DECISION_WH on '$CONN'? [y/N] " \
      "Teardown drops DOCUMENT_TRIAGE_DECISION_DEMO and DOCUMENT_TRIAGE_DECISION_WH on '$CONN'. Pass --yes to confirm."
    [[ "$ok" =~ ^[Yy]$ ]] || exit 0
  fi
  step "Running lab/cleanup.sql"; sql_file lab/cleanup.sql
  rm -f "$ENV_FILE"
  echo "Teardown complete."
}

[[ $# -gt 0 ]] || { usage; exit 1; }
sub="$1"; shift
case "$sub" in
  -h|--help|help) usage ;;
  setup)     need_uv; cmd_setup "$@" ;;
  build)     need_uv; load_env; cmd_build "$@" ;;
  notebook)  need_uv; load_env; run jupyter lab "$NOTEBOOK" "$@" ;;
  reconcile) need_uv; load_env; step "Estimated vs billed credits by step (lab/reconcile.sql)"; sf -f lab/reconcile.sql 2>&1 | grep -v '^USE \|^| status\|successfully' ;;
  sql)       need_uv; load_env; [[ -n "${1:-}" ]] || die "Usage: ./demo.sh sql <file>"; sf -f "$@" ;;
  teardown)  need_uv; cmd_teardown "$@" ;;
  *) usage; die "Unknown command: $sub" ;;
esac
