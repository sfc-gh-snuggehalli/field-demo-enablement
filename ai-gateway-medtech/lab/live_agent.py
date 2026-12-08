"""Send one live prompt through the Cortex AI Gateway with a LangChain agent + MCP tools.

The agent's LLM is pointed at the gateway: ChatAnthropic on /v1/messages for Claude
models, ChatOpenAI on /v1/chat/completions for the rest. It runs one of two routes (ROUTES):
  - medtech (default, ./demo.sh ask): the Snowflake MCP server MEDTECH_MCP, which exposes
    one governed tool: the Cortex Agent MEDTECH_SALES_AGENT (two Cortex Analyst tools over
    the sales performance and account health semantic views, plus Cortex Search over
    product knowledge: IFU summaries, clinical evidence, battlecards and policy).
  - glean (./demo.sh glean): Glean configured in AI Gateway Tools, called through the
    gateway's Tools endpoint exactly as CoCo Desktop calls it: OAuth as your Snowflake
    user (tools_oauth.py), the Glean account you authorized in Tools, read-only tools.
Every gateway call the agent makes in this turn carries the same W3C traceparent, so the
whole turn is one trace_id in AGENT_TRACE_TABLE, in Snowsight (AI Gateway > Observability),
and on the Trace Analyzer app's Trace explorer page.

The gateway records each Glean call itself ("MCP: Glean": client, user, tool, status),
whoever the client is, but not the tool's input or output yet. On the glean route the
agent also exports its own span per tool call ("MCP") carrying the arguments and result
(client_otel.py). --no-client-spans turns that off, which shows what a client without
telemetry (such as CoCo today) leaves in the trace.

Usage:
    export SNOWFLAKE_ACCOUNT=<org-account>          # e.g. myorg-myaccount
    export SNOWFLAKE_PAT=<pat>                      # or SNOWFLAKE_PAT_FILE=<path>
    python live_agent.py "Which accounts in the Northeast have the highest share-loss risk?"
    python live_agent.py --route glean              # first vetted Glean prompt
    python live_agent.py --route glean --no-client-spans
"""

from __future__ import annotations

import argparse
import asyncio
import os
import time
import uuid
from pathlib import Path
from typing import Callable

from langchain_anthropic import ChatAnthropic
from langchain_anthropic import _client_utils as anthropic_clients
from langchain_mcp_adapters.client import MultiServerMCPClient
from langchain_openai import ChatOpenAI
from langchain_openai.chat_models import _client_utils as openai_clients
from langgraph.prebuilt import create_react_agent
from mcp.shared._httpx_utils import create_mcp_http_client
from opentelemetry import context as otel_context
from opentelemetry import trace as otel_trace
from opentelemetry.trace import Status, StatusCode

import client_otel
import tools_oauth

DATABASE, SCHEMA, MCP_SERVER = "CORTEX_GATEWAY_MEDTECH_LAB", "PUBLIC", "MEDTECH_MCP"

# Tools server name in the gateway URL, the name the gateway records, and the tools the
# agent may use. Tools exposes every Glean tool (including upload/share/memory writes);
# a field agent only needs to search and read. Glean renamed enterprise_search to search
# (seen 2026-12); either name is accepted.
GLEAN = {"slug": "glean", "name": "Glean", "tools": {"search", "enterprise_search", "read_document"}}
CLIENT_UA = "medtech-field-agent/1.0 (langchain)"
# Names this agent on every gateway span (record_attributes:"gen_ai.agent.name"), so
# Snowsight and the Trace Analyzer can break traffic down by agent, not just by user.
AGENT_BAGGAGE = client_otel.baggage("medtech-field-agent", "Field Sales Assistant", team="field_sales")

_GUARDRAILS = """Always cite specific numbers and the documents used. Stay within labeled indications
and never claim clinical superiority over a competitor.
The fiscal year runs October 2025 through September 2026."""

_MEDTECH_PROMPT = """You are a field sales assistant for a medical device manufacturer. For any
question about revenue, quota, contracts, inventory, procedure share, competitors,
complaints, physicians, share-loss risk, or product labeling, clinical evidence and
policy, call medtech_sales_agent with the user's question; it queries governed Snowflake
data and documents and returns the answer."""

_GLEAN_PROMPT = """For internal guidance, playbooks and documentation in the company knowledge base, use
Glean: search to find documents, then read_document on the most relevant one.
Quote the document titles you used."""

# The demo Glean tenant indexes internal content: only the vetted Glean prompts are
# safe to run in front of an audience (demo_script.md).
ROUTES = {
    "medtech": {
        "label": "Medtech sales agent (Snowflake MCP server)",
        "servers": ("medtech",),
        "client_spans": False,
        "system": f"{_MEDTECH_PROMPT}\n\n{_GUARDRAILS}",
        "prompts": [
            "Which three Northeast accounts have the highest share-loss risk, which competitor is "
            "active there, and what does our clinical evidence say for the product at stake?",
            "Which accounts have the most consigned units close to expiry?",
            "What is quota attainment by region this fiscal year?",
        ],
    },
    "glean": {
        "label": "Glean (through AI Gateway Tools)",
        "servers": ("glean",),
        "client_spans": True,
        "system": "You are a research assistant for a medical device field sales team. "
                  f"{_GLEAN_PROMPT}\nAnswer only from what Glean returns.",
        "prompts": [
            "Search Glean for the AI Gateway Tools documentation and summarize what an admin controls",
            "Search Glean for MCP server setup guidance and summarize it in three bullets",
        ],
    },
}

# Called with {"event": "start"|"end", "server", "tool", "route", "arguments", ...}
ToolCallback = Callable[[dict], None]


def load_pat() -> str:
    pat = os.getenv("SNOWFLAKE_PAT")
    if not pat:
        path = Path(os.path.expanduser(os.getenv("SNOWFLAKE_PAT_FILE", "~/.snowflake/ai_gateway_medtech.pat")))
        if path.exists():
            pat = path.read_text().strip()
    if not pat:
        raise SystemExit("Set SNOWFLAKE_PAT (or SNOWFLAKE_PAT_FILE) to a programmatic access token.")
    return pat


def account_host() -> str:
    account = os.getenv("SNOWFLAKE_ACCOUNT")
    if not account:
        raise SystemExit("Set SNOWFLAKE_ACCOUNT, e.g. myorg-myaccount.")
    # Hostnames need hyphens, not underscores, for a valid TLS certificate
    return f"{account}.snowflakecomputing.com".replace("_", "-").lower()


def route_label(url: str) -> str:
    return "AI Gateway Tools" if "/aigateways/" in url else "Snowflake MCP server (direct)"


def traced_http_client(headers=None, timeout=None, auth=None):
    """MCP HTTP client that sends the current span as traceparent on every request.

    During a tool call the current span is that call's execute_tool span, so the
    gateway's own Tools span for the call ("MCP: Glean") nests under it.
    """
    client = create_mcp_http_client(headers=headers, timeout=timeout, auth=auth)

    async def inject(request):
        ctx = otel_trace.get_current_span().get_span_context()
        if ctx.is_valid:
            request.headers["traceparent"] = f"00-{ctx.trace_id:032x}-{ctx.span_id:016x}-01"

    client.event_hooks["request"].append(inject)
    return client


def trace_tool(tool, tracer, server_name: str, server_url: str, on_tool: ToolCallback | None):
    """Wrap an MCP tool: an execute_tool span with its arguments and result, plus live callbacks."""
    call = tool.coroutine
    base = {"server": server_name, "tool": tool.name, "route": route_label(server_url)}

    async def traced(**kwargs):
        span = tracer.start_span(f"execute_tool {tool.name}") if tracer else None
        token = otel_context.attach(otel_trace.set_span_in_context(span)) if span else None
        if span:
            span.set_attribute("gen_ai.operation.name", "execute_tool")
            span.set_attribute("gen_ai.tool.name", tool.name)
            span.set_attribute("mcp.method.name", "tools/call")
            span.set_attribute("mcp.server.name", server_name)
            span.set_attribute("mcp.server.url", server_url)
            span.set_attribute("gen_ai.tool.call.arguments", client_otel.payload(kwargs))
        if on_tool:
            on_tool({**base, "event": "start", "arguments": kwargs})
        t0 = time.perf_counter()
        try:
            result = await call(**kwargs)
        except Exception as e:
            if span:
                span.set_status(Status(StatusCode.ERROR, str(e)[:200]))
                span.record_exception(e)
            if on_tool:
                on_tool({**base, "event": "end", "ok": False, "error": str(e)[:300],
                         "ms": (time.perf_counter() - t0) * 1000})
            raise
        finally:
            if span:
                otel_context.detach(token)
        # content_and_artifact tools return (content, artifact); the content is the answer
        content = result[0] if isinstance(result, tuple) else result
        if span:
            span.set_attribute("gen_ai.tool.call.result", client_otel.payload(content))
            span.set_status(Status(StatusCode.OK))
            span.end()
        if on_tool:
            on_tool({**base, "event": "end", "ok": True, "result": content,
                     "ms": (time.perf_counter() - t0) * 1000})
        return result

    tool.coroutine = traced
    return tool


async def run(question: str, model: str = "openai-gpt-5.4", max_tokens: int = 4096,
              conversation_id: str | None = None, otel: bool | None = None, route: str = "medtech",
              on_tool: ToolCallback | None = None, verbose: bool = True) -> dict:
    """Run one agent turn. Returns trace_id, answer, servers, tools, llm_calls, elapsed_s, error."""
    spec = ROUTES[route]
    otel = spec["client_spans"] if otel is None else otel
    host, pat = account_host(), load_pat()
    tracer = client_otel.setup_tracer(host, pat) if otel else None
    root = tracer.start_span("invoke_agent medtech_field_agent") if tracer else None
    if root:
        root.set_attribute("gen_ai.operation.name", "invoke_agent")
        root.set_attribute("gen_ai.agent.name", "medtech_field_agent")
        root.set_attribute("gen_ai.request.model", model)
        root.set_attribute("gen_ai.prompt", client_otel.payload(question))
        traceparent = client_otel.traceparent(root)
        trace_id = traceparent.split("-")[1]
    else:
        trace_id = uuid.uuid4().hex
        traceparent = f"00-{trace_id}-{uuid.uuid4().hex[:16]}-01"
    headers = {"traceparent": traceparent, "baggage": AGENT_BAGGAGE}
    if conversation_id:
        headers["x-snowflake-ai-gateway-conversation-id"] = conversation_id
    out = {"trace_id": trace_id, "route": route, "model": model, "answer": None, "error": None,
           "servers": [], "tools": [], "llm_calls": 0, "elapsed_s": None}
    say = print if verbose else (lambda *a, **k: None)
    try:
        await _run(question, model, max_tokens, host, pat, headers, tracer, root, spec, on_tool, out, say)
    finally:
        if root:
            root.end()
            client_otel.shutdown()
    return out


def gateway_llm(model: str, max_tokens: int, host: str, pat: str, headers: dict):
    """Chat model pointed at the gateway: Claude on /v1/messages, all others on /v1/chat/completions."""
    # Both libraries cache one async httpx client per process; it is bound to the event loop
    # it first ran on, so a second asyncio.run (every turn in the app) fails with
    # "Event loop is closed". Clearing the caches gives each turn a client on its own loop.
    for mod in (openai_clients, anthropic_clients):
        for name in ("_cached_async_httpx_client", "_get_default_async_httpx_client"):
            getattr(getattr(mod, name, None), "cache_clear", lambda: None)()
    base = f"https://{host}/api/v2/aigateways/SNOWFLAKE"
    if model.startswith("claude"):
        # Claude models are served only on the Anthropic-compatible Messages API
        return ChatAnthropic(model=model, base_url=base, api_key=pat, max_tokens=max_tokens,
                             default_headers={"Authorization": f"Bearer {pat}", **headers})
    return ChatOpenAI(model=model, base_url=f"{base}/v1", api_key=pat,
                      max_completion_tokens=max_tokens,  # GPT-5 family rejects max_tokens
                      default_headers=headers)


async def _run(question, model, max_tokens, host, pat, headers, tracer, root, spec, on_tool, out, say):
    llm = gateway_llm(model, max_tokens, host, pat, headers)
    # traceparent on the MCP requests lets the gateway's own Tools spans join this trace;
    # the gateway records the User-Agent as the client (snow.ai_gateway.client)
    trace_hdr = {"traceparent": headers["traceparent"], "User-Agent": CLIENT_UA}
    connections, servers = {}, {}
    if "glean" in spec["servers"]:
        # Same endpoint and OAuth flow CoCo Desktop uses; a PAT is rejected here
        glean_url = tools_oauth.tools_url(host, GLEAN["slug"])
        connections["glean"] = {"transport": "http", "url": glean_url, "headers": trace_hdr,
                                "auth": tools_oauth.oauth_provider(host, GLEAN["slug"]),
                                "httpx_client_factory": traced_http_client}
        servers["glean"] = (GLEAN["name"], glean_url)
    if "medtech" in spec["servers"]:
        medtech_url = f"https://{host}/api/v2/databases/{DATABASE}/schemas/{SCHEMA}/mcp-servers/{MCP_SERVER}"
        connections["medtech"] = {"transport": "http", "url": medtech_url,
                                  "headers": {"Authorization": f"Bearer {pat}", **trace_hdr},
                                  "httpx_client_factory": traced_http_client}
        servers["medtech"] = (MCP_SERVER, medtech_url)
    mcp = MultiServerMCPClient(connections)
    tools = []
    for key in connections:
        server_tools = await mcp.get_tools(server_name=key)
        if key == "glean":
            server_tools = [t for t in server_tools if t.name in GLEAN["tools"]]
        tools += [trace_tool(t, tracer, *servers[key], on_tool) for t in server_tools]
    agent = create_react_agent(model=llm, tools=tools, prompt=spec["system"])
    out["servers"] = [{"name": n, "route": route_label(u), "url": u} for n, u in servers.values()]
    out["tools"] = [t.name for t in tools]

    say(f"trace_id : {out['trace_id']}")
    say(f"model    : {model}   client telemetry: {'on' if tracer else 'off'}")
    for s in out["servers"]:
        auth = "OAuth" if s["route"] == "AI Gateway Tools" else "PAT"
        say(f"mcp      : {s['name']} via {s['route']} ({auth})")
    say(f"tools    : {out['tools']}\n")
    t0 = time.perf_counter()
    token = otel_context.attach(otel_trace.set_span_in_context(root)) if root else None
    try:
        result = await agent.ainvoke({"messages": [{"role": "user", "content": question}]})
    except Exception as e:  # e.g. unknown model -> HTTP 400; the gateway still records an error span
        if root:
            root.set_status(Status(StatusCode.ERROR, str(e)[:200]))
        out["error"] = str(e)[:300]
        say(f"Gateway error: {out['error']}")
        say(f"The error span is still recorded: search trace_id {out['trace_id']}")
        return
    finally:
        if token is not None:
            otel_context.detach(token)
    out["elapsed_s"] = time.perf_counter() - t0

    for msg in result["messages"]:
        if msg.type == "ai":
            out["llm_calls"] += 1
            for tc in getattr(msg, "tool_calls", None) or []:
                say(f"  -> tool {tc['name']}({str(tc['args'])[:120]})")
    out["answer"] = result["messages"][-1].content
    say("\n" + out["answer"])
    if root:
        root.set_attribute("gen_ai.completion", client_otel.payload(out["answer"]))
        root.set_status(Status(StatusCode.OK))
    say(f"\n{out['llm_calls']} gateway calls in {out['elapsed_s']:.1f}s")
    say("Find this turn in Snowsight: AI Gateway > Observability > Traces, search the trace_id,")
    say("or paste it into the Trace explorer page of the Trace Analyzer app.")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("question", nargs="?", default=None,
                    help="defaults to the route's first vetted prompt")
    ap.add_argument("--route", choices=list(ROUTES), default="medtech",
                    help="medtech: the medtech sales agent; glean: Glean through AI Gateway Tools")
    ap.add_argument("--model", default="openai-gpt-5.4")
    ap.add_argument("--max-tokens", type=int, default=4096)
    ap.add_argument("--conversation-id", default=None)
    ap.add_argument("--no-client-spans", action="store_true",
                    help="don't export the client's tool spans (input/output) to the gateway")
    args = ap.parse_args()
    question = args.question or ROUTES[args.route]["prompts"][0]
    out = asyncio.run(run(question, args.model, args.max_tokens, args.conversation_id,
                          otel=False if args.no_client_spans else None, route=args.route))
    raise SystemExit(1 if out["error"] else 0)


if __name__ == "__main__":
    main()
