#!/usr/bin/env bash
# Meridian context engineering and agent orchestration lab: setup, run and teardown in one script.
#
#   ./demo.sh setup [-c <conn>] [-p <pat-file> | --create-pat]
#                        Python env (uv), app deps (npm), Snowflake objects (lab/setup.sql),
#                        versioned agents, grants and MCP servers,
#                        persona PATs and .env
#   ./demo.sh ontology   Business Ontology domain and terms (lab/ontology.py), then redeploy the
#                        Merchant Intelligence versions so V2_ONTOLOGY and V4 pick it up
#   ./demo.sh agents     redeploy agent versions (lab/deploy_agents.py) and re-apply lab/access.sql
#   ./demo.sh build [--yes] [01|02|03]
#                        run the lab notebooks headless (outputs saved in place) and print their
#                        CHECK lines; live agent calls, about 15 minutes for all three
#   ./demo.sh evals [--suite context|profile|all] [--tag t] [--no-wait]
#                        start native agent evaluations (lab/run_evals.py)
#   ./demo.sh collect [--tag t]  copy finished eval scores into EVALS.EVAL_SCORES (the scorecard)
#   ./demo.sh personas   run the profile test cases as each persona user (lab/persona_eval.py)
#   ./demo.sh smoke      both MCP servers and the Agent API as every persona, against the grants (lab/smoke.py)
#   ./demo.sh consistency [--runs N]  split-and-combine vs the journey metric, N runs each (lab/consistency.py)
#   ./demo.sh gate       per-test-case thresholds; non-zero exit on a regression (lab/run_evals.py --gate)
#   ./demo.sh ask [--persona EXEC|CSM|PARTNER_MGR] [--target profile|profile-p1|mi-v1|...] "question"
#                        one question through the Agent API, with the routing trace
#   ./demo.sh compare "question"  the same question through the profile MCP (Snowflake routes) and
#                        the domain MCP with a host model plus routing skill (lab/host_sim.py)
#   ./demo.sh notebook   open the lab notebooks in JupyterLab
#   ./demo.sh app        the Meridian Assist app (Agent SDK) at http://localhost:5173
#   ./demo.sh cowork [--detach]   attach MERIDIAN_PROFILE to the account's CoWork object so it is
#                        listed in CoWork admin and selectable in CoWork (account-level change)
#   ./demo.sh tools [--route direct|tools|glean] [--persona P] ["question"]
#                        a live LangGraph agent over MCP (lab/live_tools_agent.py); --route tools
#                        needs the README's optional Tools steps and signs in with OAuth
#   ./demo.sh pat        reissue the demo PATs (they last 7 days)
#   ./demo.sh teardown [-c <conn>] [--yes]   drop everything (lab/cleanup.sql), revoke the demo
#                        PAT and delete the PAT files and .env
#
# Under an agent (Cortex Code), in CI, or without a terminal, nothing prompts: pass -c, plus -p or
# --create-pat if there is no PAT file yet, and --yes for build and teardown.
#
# Requires uv (https://docs.astral.sh/uv/) and Node >= 22.22 for the app. The connection's user
# needs the SYSADMIN and ACCOUNTADMIN roles.
set -euo pipefail

# --- Module config -------------------------------------------------------
DATABASE="CONTEXT_ORCH_DEMO"
DEFAULT_PAT_FILE="$HOME/.snowflake/context_orch.pat"
PAT_NAME="context_orch"
# Persona service users (setup.sql section 2): CONTEXT_ORCH_<persona>_USER, role CONTEXT_ORCH_<persona>.
PERSONAS=(EXEC CSM PARTNER_MGR)
PERSONA_PAT_NAME="context_orch_persona"
PERSONA_PAT_DIR="$HOME/.snowflake"
# -------------------------------------------------------------------------

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$HERE/.env"
cd "$HERE"

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33mWARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,40p' "$HERE/demo.sh"; }

# Prompt a person at a terminal; otherwise stop and name the flag that answers it.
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

need_uv() { command -v uv >/dev/null || die "uv not found. Install: brew install uv"; }
need_node() {
  command -v node >/dev/null || die "Node >= 22.22 is required for the app (brew install node)."
  node -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22||(a===22&&b>=22)?0:1)' \
    || die "Node $(node -v) is too old; the Agent SDK needs >= 22.22."
}

load_env() {
  [[ -f "$ENV_FILE" ]] || die "No .env yet. Run ./demo.sh setup first."
  set -a; source "$ENV_FILE"; set +a
  CONN="${SNOWFLAKE_DEFAULT_CONNECTION_NAME:-}"
}

sf_value() { sf --format csv -q "$1" | tail -n 1; }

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

pat_status() {
  sf --format json -q "USE ROLE ACCOUNTADMIN; SHOW USER PROGRAMMATIC ACCESS TOKENS FOR USER \"$1\"" \
    | run python -c "$PAT_PY" "$2"
}

# Create a PAT, or rotate it if active, and save its secret. Prints the new expiry (epoch seconds).
#   issue_pat <user> <token-name> <role-restriction> <file>
issue_pat() {
  local user="$1" name="$2" role="$3" file="$4" status add stmt info
  status="$(pat_status "$user" "$name")" || die "Could not list the PATs of $user."
  add="ALTER USER \"$user\" ADD PROGRAMMATIC ACCESS TOKEN $name ROLE_RESTRICTION = '$role' DAYS_TO_EXPIRY = 7"
  case "${status%% *}" in
    NONE)   stmt="$add" ;;
    ACTIVE) stmt="ALTER USER \"$user\" ROTATE PROGRAMMATIC ACCESS TOKEN $name EXPIRE_ROTATED_TOKEN_AFTER_HOURS = 0" ;;
    *)      stmt="ALTER USER \"$user\" REMOVE PROGRAMMATIC ACCESS TOKEN $name; $add" ;;
  esac
  mkdir -p "$(dirname "$file")"
  sf --format json -q "USE ROLE ACCOUNTADMIN; $stmt" | run python -c "$PAT_PY" "$name" "$file" >/dev/null \
    || die "Could not create a PAT for $user."
  chmod 600 "$file"
  info="$(pat_status "$user" "$name")" || die "Saved the PAT to $file, but could not read its expiry."
  [[ "${info##* }" =~ ^[0-9]+$ ]] || die "Saved the PAT to $file, but SHOW lists no $name for $user."
  echo "${info##* }"
}

fmt_time() { date -r "$1" '+%Y-%m-%d %H:%M %Z' 2>/dev/null || date -d "@$1" '+%Y-%m-%d %H:%M %Z'; }
persona_pat_file() { echo "$PERSONA_PAT_DIR/context_orch_$(echo "$1" | tr '[:upper:]' '[:lower:]').pat"; }

issue_persona_pats() {
  local p exp
  PERSONA_PAT_EXPIRES_AT=""
  for p in "${PERSONAS[@]}"; do
    exp="$(issue_pat "CONTEXT_ORCH_${p}_USER" "$PERSONA_PAT_NAME" "CONTEXT_ORCH_$p" "$(persona_pat_file "$p")")" || exit 1
    echo "  CONTEXT_ORCH_${p}_USER (CONTEXT_ORCH_$p) -> $(persona_pat_file "$p")"
    [[ -z "$PERSONA_PAT_EXPIRES_AT" || $exp -lt $PERSONA_PAT_EXPIRES_AT ]] && PERSONA_PAT_EXPIRES_AT="$exp"
  done
  app_mcp_secret
  return 0
}

# The deployed app's Compare page runs as the EXEC persona (lab/app_compare_access.sql), so its PAT
# also lives in the secret OPS.MERIDIAN_MCP_PAT; App Runtime refreshes the mounted files. The PAT
# goes in on stdin, never on the command line.
app_mcp_secret() {
  local pat
  pat="$(tr -d '\r\n' < "$(persona_pat_file EXEC)")" || return 0
  [[ "$pat" =~ ^[A-Za-z0-9._=-]+$ ]] || { warn "The EXEC PAT has unexpected characters; MERIDIAN_MCP_PAT not updated."; return 0; }
  sf -i >/dev/null <<EOSQL || warn "Could not update the secret $DATABASE.OPS.MERIDIAN_MCP_PAT (Compare on App Runtime)."
USE ROLE SYSADMIN;
CREATE SECRET IF NOT EXISTS $DATABASE.OPS.MERIDIAN_MCP_PAT TYPE = PASSWORD USERNAME = 'CONTEXT_ORCH_EXEC_USER' PASSWORD = 'unset'
  COMMENT = 'Meridian Assist on App Runtime: EXEC persona PAT for Compare (demo.sh pat refreshes it)';
ALTER SECRET $DATABASE.OPS.MERIDIAN_MCP_PAT SET USERNAME = 'CONTEXT_ORCH_EXEC_USER' PASSWORD = '$pat';
EOSQL
  echo "  CONTEXT_ORCH_EXEC_USER PAT -> secret $DATABASE.OPS.MERIDIAN_MCP_PAT (deployed app's Compare)"
}

check_pat() {
  [[ "${1:-}" =~ ^[0-9]+$ ]] || return 0
  local left=$(( $1 - $(date +%s) ))
  (( left > 0 )) || die "$2 expired on $(fmt_time "$1"). Run ./demo.sh pat to reissue it."
  (( left > 86400 )) || warn "$2 expires on $(fmt_time "$1"). Run ./demo.sh pat to reissue it."
}
need_pat() { check_pat "${PAT_EXPIRES_AT:-}" "Your PAT (${SNOWFLAKE_PAT_FILE:-})"; }

persona_files_csv() {
  local p out=""
  for p in "${PERSONAS[@]}"; do out+="${out:+,}$p=$(persona_pat_file "$p")"; done
  echo "$out"
}

write_env() {
  ( umask 077
    cat > "$ENV_FILE" <<EOF
# Written by ./demo.sh setup. demo.sh loads this before every command.
SNOWFLAKE_DEFAULT_CONNECTION_NAME=$CONN
SNOWFLAKE_ACCOUNT=$SF_ACCOUNT
SNOWFLAKE_USER=$SF_USER
SNOWFLAKE_PAT_FILE=$PAT_FILE
PERSONA_PAT_FILES=$(persona_files_csv)
PAT_EXPIRES_AT=${PAT_EXPIRES_AT:-}
PERSONA_PAT_EXPIRES_AT=${PERSONA_PAT_EXPIRES_AT:-}
EOF
  )
  # The app reads its own .env (server-side only; never bundled for the browser).
  ( umask 077
    sed -e "s|^SNOWFLAKE_ACCOUNT=.*|SNOWFLAKE_ACCOUNT=$SF_ACCOUNT|" \
        -e "s|^SNOWFLAKE_USER=.*|SNOWFLAKE_USER=$SF_USER|" \
        -e "s|^SNOWFLAKE_PAT_FILE=.*|SNOWFLAKE_PAT_FILE=$PAT_FILE|" \
        -e "s|^SNOWFLAKE_ROLE=.*|SNOWFLAKE_ROLE=SYSADMIN|" \
        -e "s|^PERSONA_PAT_FILES=.*|PERSONA_PAT_FILES=$(persona_files_csv)|" \
        -e "s|^DEV_USER=.*|DEV_USER=$SF_USER|" \
        "$HERE/app/.env.example" > "$HERE/app/.env" )
}

deploy_agents() {
  step "Versioned agents (lab/deploy_agents.py)"
  run python lab/deploy_agents.py "$@"
  step "Grants and MCP servers (lab/access.sql)"
  sql_file lab/access.sql
}

cmd_setup() {
  local pat_arg="" create_pat=0 status ok
  CONN="" PAT_EXPIRES_AT="" PERSONA_PAT_EXPIRES_AT=""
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
  if command -v node >/dev/null; then need_node; (cd app && npm ci --no-audit --no-fund >/dev/null) && echo "  app deps ok"
  else warn "Node not found: the app needs Node >= 22.22 (everything else works without it)."; fi

  if [[ -z "$CONN" ]]; then
    echo "Snowflake CLI connections:"; run snow connection list 2>/dev/null || true
    ask CONN "Connection name to use: " "Pass -c <connection>, one of the connections listed above."
  fi
  run snow connection test -c "$CONN" >/dev/null || die "Connection '$CONN' failed 'snow connection test'."
  IFS=, read -r SF_USER SF_ACCOUNT < <(sf_value "SELECT CURRENT_USER(), CURRENT_ORGANIZATION_NAME()||'-'||CURRENT_ACCOUNT_NAME()")
  [[ -n "${SF_USER:-}" ]] || die "Could not read the current user from connection '$CONN'."
  echo "Connected as $SF_USER on $SF_ACCOUNT"

  step "Data, semantic views, search, specialist agents (lab/setup.sql)"
  sql_file lab/setup.sql
  step "Eval sets and reference results (lab/evals)"
  sql_file lab/evals/eval_sets.sql
  sql_file lab/evals/results_snapshot.sql
  export SNOWFLAKE_DEFAULT_CONNECTION_NAME="$CONN"
  deploy_agents

  step "Programmatic access tokens"
  PAT_FILE="${pat_arg:-$DEFAULT_PAT_FILE}"; PAT_FILE="${PAT_FILE/#\~/$HOME}"
  if [[ -s "$PAT_FILE" ]]; then
    echo "Using your PAT at $PAT_FILE"
    if [[ "$PAT_FILE" == "$DEFAULT_PAT_FILE" ]]; then
      status="$(pat_status "$SF_USER" "$PAT_NAME")" || die "Could not list the PATs of $SF_USER."
      [[ "${status%% *}" == NONE ]] && warn "$SF_USER has no $PAT_NAME PAT, so $PAT_FILE is stale. Run ./demo.sh pat." \
        || PAT_EXPIRES_AT="${status##* }"
    fi
  else
    if [[ $create_pat -eq 0 ]]; then
      ask ok "No PAT at $PAT_FILE. Create one for $SF_USER (SYSADMIN, 7 days)? [Y/n] " \
        "No PAT at $PAT_FILE. Pass -p <pat-file>, or --create-pat to create one for $SF_USER (SYSADMIN, 7 days)."
      [[ "$ok" =~ ^[Nn]$ ]] && die "The lab needs a PAT. Save one to $PAT_FILE or pass -p <file>."
    fi
    PAT_EXPIRES_AT="$(issue_pat "$SF_USER" "$PAT_NAME" SYSADMIN "$PAT_FILE")" || exit 1
    echo "Saved your PAT to $PAT_FILE"
  fi
  echo "Persona PATs (role-restricted; the app and lab/persona_eval.py use them):"
  issue_persona_pats

  step "Writing .env and app/.env"
  write_env
  echo "Wrote $ENV_FILE and $HERE/app/.env"

  step "Done"
  cat <<EOF
Next:
  ./demo.sh ontology    # Business Ontology terms (adds the V2_ONTOLOGY version)
  ./demo.sh ask "How many partner-sourced deals did we win in October 2026?"
  ./demo.sh evals       # native evaluations (10-25 minutes), then ./demo.sh collect
  ./demo.sh personas    # restricted-access and incomplete-result test cases
  ./demo.sh app         # Meridian Assist at http://localhost:5173
Teardown: ./demo.sh teardown
EOF
}

cmd_pat() {
  load_env
  SF_USER="$SNOWFLAKE_USER" SF_ACCOUNT="$SNOWFLAKE_ACCOUNT" PAT_FILE="$SNOWFLAKE_PAT_FILE"
  if [[ "$PAT_FILE" == "$DEFAULT_PAT_FILE" ]]; then
    step "Reissuing your PAT ($PAT_NAME)"
    PAT_EXPIRES_AT="$(issue_pat "$SF_USER" "$PAT_NAME" SYSADMIN "$PAT_FILE")" || exit 1
  else
    warn "Your PAT at $PAT_FILE was passed with -p, so demo.sh leaves it alone."
  fi
  step "Reissuing the persona PATs"; issue_persona_pats
  write_env; echo "Updated $ENV_FILE and app/.env"
}

PROFILE_FQN="$DATABASE.AGENTS.MERIDIAN_PROFILE"

# The account's CoWork object (there is at most one), or empty if the account has none.
cowork_object() {
  sf --format json -q "USE ROLE ACCOUNTADMIN; SHOW SNOWFLAKE INTELLIGENCES" \
    | run python -c 'import json,sys
rows=[r for x in json.load(sys.stdin) for r in (x if isinstance(x,list) else [x]) if isinstance(r,dict) and r.get("name")]
print(rows[0]["name"] if rows else "")'
}

profile_attached() {
  sf --format json -q "USE ROLE ACCOUNTADMIN; SHOW AGENTS IN SNOWFLAKE INTELLIGENCE $1" \
    | run python -c 'import json,sys
rows=[r for x in json.load(sys.stdin) for r in (x if isinstance(x,list) else [x]) if isinstance(r,dict)]
sys.exit(0 if any(".".join(str(r.get(k)) for k in ("database_name","schema_name","name")).upper()==sys.argv[1] for r in rows) else 1)' "$PROFILE_FQN"
}

cmd_cowork() {
  local si detach=0
  [[ "${1:-}" == "--detach" ]] && detach=1
  si="$(cowork_object)"
  if [[ -z "$si" ]]; then
    [[ $detach -eq 1 ]] && { echo "No CoWork object; nothing to detach."; return 0; }
    die "This account has no CoWork object yet. Open AI & ML > CoWork Admin once (it creates SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT), then re-run."
  fi
  if [[ $detach -eq 1 ]]; then
    if profile_attached "$si"; then
      sf -q "USE ROLE ACCOUNTADMIN; ALTER SNOWFLAKE INTELLIGENCE $si DROP AGENT $PROFILE_FQN" >/dev/null
      echo "Detached $PROFILE_FQN from $si."
    else echo "$PROFILE_FQN is not attached to $si."; fi
    return 0
  fi
  step "Attaching $PROFILE_FQN to the CoWork object $si"
  if profile_attached "$si"; then echo "  already attached"
  else sf -q "USE ROLE ACCOUNTADMIN; ALTER SNOWFLAKE INTELLIGENCE $si ADD AGENT $PROFILE_FQN" >/dev/null; echo "  attached"; fi
  # Seeing the list needs USAGE on the CoWork object; using the profile needs USAGE on its database,
  # schema and the profile itself (lab/access.sql grants those to the persona roles).
  local r
  for r in SYSADMIN CONTEXT_ORCH_EXEC CONTEXT_ORCH_CSM CONTEXT_ORCH_PARTNER_MGR; do
    sf -q "USE ROLE ACCOUNTADMIN; GRANT USAGE ON SNOWFLAKE INTELLIGENCE $si TO ROLE $r" >/dev/null
  done
  echo "  USAGE on $si granted to SYSADMIN and the persona roles"
  cat <<EOF
CoWork admin (AI & ML > CoWork Admin) now lists "Meridian Assist" under Profiles. It lives in
$DATABASE.AGENTS, not SNOWFLAKE_INTELLIGENCE.PROFILES, so CoWork admin shows it but cannot edit it:
change it in lab/agents/specs and run ./demo.sh agents. CoWork runs as your default role; use a role
with USAGE on the profile (SYSADMIN owns it). Detach with ./demo.sh cowork --detach.
EOF
}

NOTEBOOKS=(lab/01-context-engineering.ipynb lab/02-orchestration.ipynb lab/03-evals.ipynb)

cmd_build() {
  local yes=0 ok="" nb picked=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes) yes=1; shift ;;
      01|02|03) picked+=(lab/"$1"-*.ipynb); shift ;;
      *) die "Unknown option for build: $1 (use --yes and optionally 01, 02 or 03)" ;;
    esac
  done
  [[ ${#picked[@]} -gt 0 ]] || picked=("${NOTEBOOKS[@]}")
  if [[ $yes -eq 0 ]]; then
    ask ok "Run ${#picked[@]} notebook(s) on '$CONN' (live agent calls, about 15 minutes for all three)? [y/N] " \
      "Build runs ${picked[*]} on '$CONN' with live agent calls (about 15 minutes for all three). Pass --yes to confirm."
    [[ "$ok" =~ ^[Yy]$ ]] || exit 0
  fi
  need_pat
  mkdir -p "$HERE/.logs"
  for nb in "${picked[@]}"; do
    local log="$HERE/.logs/build-$(basename "$nb" .ipynb).log"
    step "Running $nb (outputs saved into the notebook; log in .logs/$(basename "$log"))"
    if run jupyter nbconvert --to notebook --execute --inplace \
         --ExecutePreprocessor.timeout=1800 --ExecutePreprocessor.kernel_name=python3 \
         "$nb" > "$log" 2>&1; then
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
    else
      tail -n 40 "$log" >&2
      die "$nb failed; see .logs/$(basename "$log") and the failing cell's output in the notebook"
    fi
  done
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
  [[ -n "$CONN" ]] || ask CONN "Connection name to use: " "Pass -c <connection>."
  if [[ $yes -eq 0 ]]; then
    ask ok "Drop $DATABASE, its warehouse, persona users, roles and integrations on '$CONN'? [y/N] " \
      "Teardown drops $DATABASE and its account-level objects on '$CONN'. Pass --yes to confirm."
    [[ "$ok" =~ ^[Yy]$ ]] || exit 0
  fi
  step "Detaching the profile from CoWork"
  cmd_cowork --detach || warn "Could not detach $PROFILE_FQN from the CoWork object; run ALTER SNOWFLAKE INTELLIGENCE ... DROP AGENT $PROFILE_FQN."
  step "Business Ontology domain (lab/ontology.py --drop)"
  SNOWFLAKE_DEFAULT_CONNECTION_NAME="$CONN" run python lab/ontology.py --drop || warn "Ontology cleanup failed; drop the 'Meridian Metrics' domain in Snowsight."
  step "Running lab/cleanup.sql"; sql_file lab/cleanup.sql
  step "Revoking the demo PAT and deleting the PAT files"
  # Persona tokens died with their users in cleanup.sql; yours belongs to your own user.
  sf -q "ALTER USER REMOVE PROGRAMMATIC ACCESS TOKEN $PAT_NAME" >/dev/null 2>&1 \
    || warn "Could not remove PAT $PAT_NAME from your user (already gone?)."
  local p
  for p in EXEC CSM PARTNER_MGR; do
    rm -f "$PERSONA_PAT_DIR/context_orch_$(echo "$p" | tr '[:upper:]' '[:lower:]').pat"
  done
  rm -f "$DEFAULT_PAT_FILE" "$ENV_FILE" "$HERE/app/.env"
  rm -rf "$HOME/.snowflake/context_orch_tools"   # Tools OAuth tokens (lab/tools_oauth.py)
  echo "Teardown complete. Removed the PAT files under ~/.snowflake, .env and app/.env."
}

[[ $# -gt 0 ]] || { usage; exit 1; }
sub="$1"; shift
case "$sub" in
  -h|--help|help) usage ;;
  setup)    need_uv; cmd_setup "$@" ;;
  ontology) need_uv; load_env; run python lab/ontology.py "$@"; deploy_agents --steps mi ;;
  agents)   need_uv; load_env; deploy_agents "$@" ;;
  build)    need_uv; load_env; cmd_build "$@" ;;
  evals)    need_uv; load_env; run python lab/run_evals.py "$@" ;;
  collect)  need_uv; load_env; run python lab/run_evals.py --collect "$@" ;;
  personas) need_uv; load_env; check_pat "${PERSONA_PAT_EXPIRES_AT:-}" "The persona PATs"; run python lab/persona_eval.py "$@" ;;
  gate)     need_uv; load_env; run python lab/run_evals.py --gate "$@" ;;
  smoke)    need_uv; load_env; need_pat; check_pat "${PERSONA_PAT_EXPIRES_AT:-}" "The persona PATs"; run python lab/smoke.py "$@" ;;
  consistency) need_uv; load_env; need_pat; run python lab/consistency.py "$@" ;;
  ask)      need_uv; load_env; need_pat; run python lab/ask.py "$@" ;;
  compare)  need_uv; load_env; need_pat; run python lab/host_sim.py "$@" ;;
  notebook) need_uv; load_env; run jupyter lab lab/ "$@" ;;
  app)      need_uv; need_node; load_env; need_pat; cd app; npm run dev ;;
  cowork)   need_uv; load_env; cmd_cowork "$@" ;;
  tools)    need_uv; load_env; need_pat; run python lab/live_tools_agent.py "$@" ;;
  pat)      need_uv; cmd_pat "$@" ;;
  teardown) need_uv; cmd_teardown "$@" ;;
  *) usage; die "Unknown command: $sub" ;;
esac
