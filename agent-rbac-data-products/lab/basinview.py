"""Shared helpers for the lab, the recorder and the live server.

Two kinds of session:
  admin     the presenter's own connection from .env (an OAuth connection with a
            refresh token, opened by name). Used for history lookups and for the
            one scenario that changes a user setting.
  persona   a Basinview person signed in with a key-pair JWT. REST and MCP calls
            authorize as that person's DEFAULT_ROLE, exactly as an External OAuth
            token passed through from an IdP would.

Private keys are read from BASINVIEW_KEY_DIR and only used to sign JWTs. Tokens
and keys are never logged or returned.
"""
from __future__ import annotations

import base64
import hashlib
import itertools
import json
import os
import time
from dataclasses import dataclass
from pathlib import Path

import httpx
import jwt
import snowflake.connector
from cryptography.hazmat.primitives import serialization

MODULE_DIR = Path(__file__).resolve().parent.parent
AGENT_DB, AGENT_SCHEMA = "BASINVIEW_AI", "AGENTS"
AGENTS = {"main": "FIELD_OPS_ASSISTANT", "direct": "FIELD_OPS_ASSISTANT_DIRECT", "assist": "BASINVIEW_ASSIST"}
MCP_SERVER = "FIELD_OPS_MCP"
MCP_TOOL = "field_ops_assistant"
WAREHOUSE = "BASINVIEW_WH"


@dataclass(frozen=True)
class Persona:
    key: str
    user: str
    login: str
    name: str
    title: str
    role: str


PERSONAS = {
    "fiona": Persona("fiona", "BASINVIEW_FIONA", "fiona.finance@basinview.example", "Fiona", "Finance analyst", "BASINVIEW_FINANCE_ANALYST"),
    "omar": Persona("omar", "BASINVIEW_OMAR", "omar.ops@basinview.example", "Omar", "Operations engineer, North Basin", "BASINVIEW_OPS_ENGINEER_NORTH"),
    "sofia": Persona("sofia", "BASINVIEW_SOFIA", "sofia.ops@basinview.example", "Sofia", "Operations engineer, South Basin", "BASINVIEW_OPS_ENGINEER_SOUTH"),
    "dana": Persona("dana", "BASINVIEW_DANA", "dana.ops@basinview.example", "Dana", "Operations engineer, North, also a core analyst", "BASINVIEW_OPS_ENGINEER_NORTH"),
    "casey": Persona("casey", "BASINVIEW_CASEY", "casey.contractor@basinview.example", "Casey", "External contractor", "BASINVIEW_CONTRACTOR"),
    "app_svc": Persona("app_svc", "BASINVIEW_APP_SVC", "BASINVIEW_APP_SVC", "App service account", "Shared account used by an external app", "BASINVIEW_APP_SERVICE"),
}


def load_env() -> None:
    """Read <module>/.env (written by ./demo.sh setup) into os.environ, without overriding."""
    env = MODULE_DIR / ".env"
    if not env.exists():
        return
    for line in env.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            os.environ.setdefault(k.strip(), v.strip())


load_env()


def account() -> str:
    return os.environ["SNOWFLAKE_ACCOUNT"]


def host() -> str:
    """REST host. Hostnames take hyphens where account names have underscores."""
    return f"https://{account().lower().replace('_', '-')}.snowflakecomputing.com"


def agent_url(agent: str = "main") -> str:
    return f"{host()}/api/v2/databases/{AGENT_DB}/schemas/{AGENT_SCHEMA}/agents/{AGENTS[agent]}:run"


def mcp_url() -> str:
    return f"{host()}/api/v2/databases/{AGENT_DB}/schemas/{AGENT_SCHEMA}/mcp-servers/{MCP_SERVER}"


def _key_path(p: Persona) -> Path:
    return Path(os.environ.get("BASINVIEW_KEY_DIR", "~/.snowflake/keys")).expanduser() / f"basinview_{p.key}.p8"


def _private_key(p: Persona):
    with open(_key_path(p), "rb") as fh:
        return serialization.load_pem_private_key(fh.read(), password=None)


class KeyPairAuth:
    """Short-lived key-pair JWTs for one persona. Key-pair JWTs name the user by LOGIN_NAME."""

    def __init__(self, persona: Persona):
        self.persona = persona
        self._key = _private_key(persona)
        der = self._key.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
        self._fp = "SHA256:" + base64.b64encode(hashlib.sha256(der).digest()).decode()
        self._token, self._exp = None, 0.0

    def token(self) -> str:
        now = time.time()
        if self._token is None or now > self._exp - 60:
            q = f"{account().upper()}.{self.persona.login.upper()}"
            self._exp = now + 50 * 60
            self._token = jwt.encode({"iss": f"{q}.{self._fp}", "sub": q, "iat": int(now), "exp": int(self._exp)},
                                     self._key, algorithm="RS256")
        return self._token

    def headers(self) -> dict:
        return {"Authorization": f"Bearer {self.token()}", "X-Snowflake-Authorization-Token-Type": "KEYPAIR_JWT"}


def admin_conn():
    """The presenter's own session, from the connection named in .env."""
    return snowflake.connector.connect(connection_name=os.environ["SNOWFLAKE_DEFAULT_CONNECTION_NAME"])


def persona_conn(p: Persona):
    pk = _private_key(p).private_bytes(serialization.Encoding.DER, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
    return snowflake.connector.connect(account=account(), user=p.login, private_key=pk, warehouse=WAREHOUSE)


def persona_sql(p: Persona, statements: list[str]) -> list[dict]:
    """Run statements as a persona; each result is {sql, ok, columns, rows} or {sql, ok, error}."""
    out = []
    try:
        conn = persona_conn(p)
    except Exception as e:  # sign-in refused (no such user, no key) is itself evidence
        return [{"sql": s, "ok": False, "error": f"sign-in failed: {str(e)[:300]}"} for s in statements]
    try:
        for s in statements:
            try:
                cur = conn.cursor()
                cur.execute(s)
                out.append({"sql": s, "ok": True, "columns": [d[0] for d in cur.description or []],
                            "rows": [[None if v is None else str(v) for v in r] for r in cur.fetchall()]})
            except Exception as e:
                out.append({"sql": s, "ok": False, "error": str(e).split("\n", 2)[-1][:400]})
    finally:
        conn.close()
    return out


def _sse(resp: httpx.Response):
    """Yield (event, data) pairs from a text/event-stream response."""
    ev, data = None, []
    for line in itertools.chain(resp.iter_lines(), [""]):
        if line.startswith("event:"):
            ev = line[6:].strip()
        elif line.startswith("data:"):
            data.append(line[5:].strip())
        elif line == "" and data:
            raw = "\n".join(data)
            data = []
            try:
                yield ev, json.loads(raw)
            except ValueError:
                yield ev, raw


def run_agent(p: Persona | None, question: str, agent: str = "main", on_event=None, timeout: float = 600,
              auth: dict | None = None) -> dict:
    """One streamed agent :run as a persona (or with ready-made `auth` headers, e.g. a passed-through
    OAuth token). Returns {status, events, elapsed_ms, error?}.
    on_event(event, data, t_ms) is called as each event arrives (used by the live server)."""
    body = {"messages": [{"role": "user", "content": [{"type": "text", "text": question}]}], "stream": True}
    headers = {**(auth or KeyPairAuth(p).headers()), "Content-Type": "application/json", "Accept": "text/event-stream"}
    t0, events = time.monotonic(), []
    try:
        with httpx.Client(timeout=httpx.Timeout(timeout, connect=30)) as http:
            with http.stream("POST", agent_url(agent), headers=headers, json=body) as r:
                if r.status_code >= 400:
                    return {"status": r.status_code, "events": [], "elapsed_ms": int((time.monotonic() - t0) * 1000),
                            "error": r.read().decode(errors="replace")[:1500]}
                for ev, data in _sse(r):
                    t = int((time.monotonic() - t0) * 1000)
                    if ev in ("response.thinking.delta", "response.text.delta", "response.tool_result.status"):
                        continue
                    events.append({"event": ev, "data": data, "t": t})
                    if on_event:
                        on_event(ev, data, t)
                status = r.status_code
    except httpx.HTTPError as e:
        return {"status": 0, "events": events, "elapsed_ms": int((time.monotonic() - t0) * 1000), "error": str(e)[:500]}
    return {"status": status, "events": events, "elapsed_ms": int((time.monotonic() - t0) * 1000)}


def run_mcp(p: Persona | None, question: str, timeout: float = 600, auth: dict | None = None,
            tool: str = MCP_TOOL) -> dict:
    """tools/list + tools/call on the managed MCP server as a persona (or with ready-made `auth` headers).
    Returns {status, tools, agent_response, elapsed_ms, error?}; agent_response is the agent's JSON."""
    headers = {**(auth or KeyPairAuth(p).headers()), "Content-Type": "application/json", "Accept": "application/json, text/event-stream"}
    t0 = time.monotonic()
    with httpx.Client(timeout=httpx.Timeout(timeout, connect=30)) as http:
        r = http.post(mcp_url(), headers=headers, json={"jsonrpc": "2.0", "id": 1, "method": "tools/list"})
        if r.status_code >= 400:
            return {"status": r.status_code, "tools": [], "agent_response": None,
                    "elapsed_ms": int((time.monotonic() - t0) * 1000), "error": r.text[:1500]}
        tools = [t.get("name") for t in r.json().get("result", {}).get("tools", [])]
        call = {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": tool, "arguments": {"text": question}}}
        result = None
        with http.stream("POST", mcp_url(), headers=headers, json=call) as resp:
            status = resp.status_code
            if status >= 400:
                return {"status": status, "tools": tools, "agent_response": None,
                        "elapsed_ms": int((time.monotonic() - t0) * 1000), "error": resp.read().decode()[:1500]}
            if "text/event-stream" in resp.headers.get("content-type", ""):
                for _, msg in _sse(resp):
                    if isinstance(msg, dict) and msg.get("id") == 2:
                        result = msg
            else:
                result = json.loads(resp.read())
    elapsed = int((time.monotonic() - t0) * 1000)
    if not result or "error" in result:
        return {"status": status, "tools": tools, "agent_response": None, "elapsed_ms": elapsed,
                "error": json.dumps((result or {}).get("error", "no result"))[:1500]}
    text = "\n".join(b.get("text", "") for b in result["result"].get("content", []) if b.get("type") == "text")
    try:
        agent_response = json.loads(text)
    except ValueError:
        agent_response = {"content": [{"type": "text", "text": text}]}
    return {"status": status, "tools": tools, "agent_response": agent_response, "elapsed_ms": elapsed}


# ── Reading an agent run ────────────────────────────────────────────────────

def _tool_json(tool_result: dict) -> dict:
    for c in tool_result.get("content") or []:
        if isinstance(c.get("json"), dict):
            return c["json"]
    return {}


def summarize(events: list[dict] | None = None, agent_response: dict | None = None) -> dict:
    """Reduce a streamed run (events) or a final agent JSON (MCP) to what the demo shows:
    warnings, tool calls with SQL/rows/errors, answer text, request ids."""
    warnings, calls, answer, meta = [], [], [], {}
    uses: dict[str, dict] = {}

    def add_table(tbl: dict, routed_to=None, t=None):
        rs = tbl.get("result_set") or {}
        calls.append({"id": tbl.get("tool_use_id"), "name": "system_execute_sql", "type": "system_execute_sql",
                      "input": {}, "status": "success", "query_id": tbl.get("query_id"), "sql": None,
                      "semantic_view": None, "title": tbl.get("title"), "routed_to": routed_to, "t": t, "t_done": t,
                      "columns": [c.get("name") for c in (rs.get("resultSetMetaData") or {}).get("rowType", [])],
                      "rows": (rs.get("data") or [])[:25], "error": None, "error_code": None})

    def on_use(tu: dict, t=None):
        entry = {"id": tu.get("tool_use_id"), "name": tu.get("name"), "type": tu.get("type"),
                 "input": tu.get("input") or {}, "t": t}
        uses[entry["id"]] = entry
        calls.append(entry)

    def on_result(tr: dict, t=None):
        j = _tool_json(tr)
        entry = uses.get(tr.get("tool_use_id")) or {"id": tr.get("tool_use_id"), "name": tr.get("name"), "input": {}}
        if entry not in calls:
            calls.append(entry)
        if entry.get("type") == "agent_router" or "subagent_events" in j:
            # A profile's router returns the routed agent's tables (with query ids), not its SQL.
            entry.update({"status": tr.get("status"), "t_done": t, "routed_to": j.get("display_name")})
            for ev in j.get("subagent_events") or []:
                if "table" in ev:
                    add_table(ev["table"], routed_to=j.get("display_name"), t=t)
            return
        rs = j.get("result_set") or {}
        cols = [c.get("name") for c in (rs.get("resultSetMetaData") or {}).get("rowType", [])]
        err = j.get("error")
        entry.update({
            "status": tr.get("status"), "t_done": t,
            "semantic_view": j.get("semantic_view_fqn") or j.get("semantic_model_path"),
            "sql": j.get("sql"), "query_id": j.get("query_id"),
            "columns": cols, "rows": (rs.get("data") or [])[:25],
            "error": (err.get("message") if isinstance(err, dict) else err),
            "error_code": err.get("error_code") if isinstance(err, dict) else None,
        })

    if events is not None:
        for e in events:
            ev, d, t = e["event"], e["data"], e.get("t")
            if not isinstance(d, dict):
                continue
            if ev == "response.warning":
                warnings.append({"code": d.get("code"), "message": d.get("message"), "t": t})
            elif ev == "response.tool_use":
                on_use(d, t)
            elif ev == "response.tool_result":
                on_result(d, t)
            elif ev == "response.text":
                answer.append(d.get("text", ""))
            elif ev == "response":
                meta = d.get("metadata") or {}
                for w in d.get("warnings") or []:
                    if not any(x["message"] == w.get("message") for x in warnings):
                        warnings.append({"code": w.get("code"), "message": w.get("message"), "t": t})
            elif ev == "error":
                warnings.append({"code": d.get("code"), "message": d.get("message"), "t": t, "error": True})
    elif agent_response is not None:
        for w in agent_response.get("warnings") or []:
            warnings.append({"code": w.get("code"), "message": w.get("message")})
        for b in agent_response.get("content") or []:
            k = b.get("type")
            if k == "tool_use":
                on_use(b.get("tool_use") or {})
            elif k == "tool_result":
                on_result(b.get("tool_result") or {})
            elif k == "text":
                answer.append(b.get("text", ""))
            elif k == "table":
                # MCP returns the final content only: no tool calls, but each result table
                # carries its query id. The SQL text is filled in from query history.
                add_table(b.get("table") or {})
        meta = agent_response.get("metadata") or {}

    sql_calls = [c for c in calls if c.get("type") == "system_execute_sql" or c.get("name") == "system_execute_sql"]
    routes = [{"to": (c.get("input") or {}).get("display_name"), "agent": (c.get("input") or {}).get("subagent_name"), "t": c.get("t")}
              for c in calls if c.get("type") == "agent_router"]
    context_calls = [c for c in calls if c.get("type") == "system_agentic_semantic_context"]
    return {
        "warnings": warnings,
        "tool_calls": calls,
        "analyst_tools": sorted({c["name"] for c in context_calls}),
        "sql_calls": sql_calls,
        "routes": routes,
        "answer": "".join(answer).strip(),
        "thread_id": meta.get("thread_id"),
        "run_id": meta.get("run_id"),
        "model": meta.get("orchestration_model"),
    }


def query_history(conn, user: str, since_ms: int, limit: int = 200) -> list[dict]:
    """Agent-issued queries for a user since an epoch-ms timestamp (INFORMATION_SCHEMA, no lag)."""
    cur = conn.cursor(snowflake.connector.DictCursor)
    cur.execute(
        """SELECT QUERY_ID, QUERY_TEXT, ROLE_NAME, AGENT_TYPE, EXECUTION_STATUS, ERROR_MESSAGE, START_TIME, TOTAL_ELAPSED_TIME
           FROM TABLE(BASINVIEW_AI.INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER(USER_NAME => %s, RESULT_LIMIT => %s))
           WHERE START_TIME >= TO_TIMESTAMP_LTZ(%s, 3) AND AGENT_TYPE IS NOT NULL
           ORDER BY START_TIME""", (user, limit, since_ms))
    return [{k.lower(): (str(v) if v is not None and k == "START_TIME" else v) for k, v in r.items()} for r in cur.fetchall()]


def fill_sql_from_history(summary: dict, history: list[dict]) -> None:
    """For MCP runs: attach each result table's SQL text (and its semantic view) from query history."""
    by_id = {h["query_id"]: h for h in history}
    for c in summary.get("sql_calls", []):
        h = by_id.get(c.get("query_id"))
        if h and not c.get("sql"):
            c["sql"] = (h.get("query_text") or "").strip()
            c["semantic_view"] = c.get("semantic_view") or _sv_for(c["sql"])


def _sv_for(sql: str) -> str | None:
    for frag, sv in (("BASINVIEW_DP_FINANCE.", "BASINVIEW_DP_FINANCE.ANALYTICS.SV_FINANCE"),
                     ("BASINVIEW_DP_OPERATIONS.", "BASINVIEW_DP_OPERATIONS.ANALYTICS.SV_OPERATIONS"),
                     ("BASINVIEW_CORE.", "BASINVIEW_CORE.SEMANTIC.SV_CORE_DIRECT"),
                     ("BASINVIEW_CERTIFIED.", "BASINVIEW_CERTIFIED.REFERENCE.SV_ASSET_REFERENCE")):
        if frag in (sql or "").upper():
            return sv
    return None
