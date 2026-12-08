"""Agent mode for the Live prompt page: Glean through AI Gateway Tools, from the app.

Runs the LangChain field agent on its glean route: the agent calls Glean at the
gateway's Tools endpoint, as CoCo Desktop does. Tool calls stream in as they happen
(from the agent's own callbacks, so no ingestion wait), then the page polls
AGENT_TRACE_TABLE until the spans for the same trace_id land: the gateway's model
calls, the gateway's record of each Glean call, and (if on) the client spans with
each call's input and output.

Local only: the agent needs the PAT and the cached AI Gateway Tools OAuth token
(./demo.sh tools-login), which the SiS container doesn't have.
"""

from __future__ import annotations

import asyncio
import json
import sys
import time
from pathlib import Path

import streamlit as st

from trace_queries import CLIENT_SCOPE, TOOLS_SCOPE, load_trace, span_waterfall

LAB = Path(__file__).resolve().parent.parent / "lab"
if str(LAB) not in sys.path:
    sys.path.insert(0, str(LAB))

import live_agent  # noqa: E402
import tools_oauth  # noqa: E402

CUSTOM = "Custom question..."
# Every model verified with tool calling through the gateway (Claude runs on /v1/messages)
AGENT_MODELS = ["openai-gpt-5.4", "openai-gpt-5.4-mini", "openai-gpt-5-mini", "openai-gpt-5-nano",
                "claude-sonnet-4-5", "claude-sonnet-5-5", "claude-haiku-4-5", "kimi-k3", "deepseek-v4-flash"]
POLL_SECONDS, POLL_EVERY = 150, 5


def _preview(value, limit: int = 4000) -> str:
    text = value if isinstance(value, str) else json.dumps(value, default=str, indent=1)
    return text if len(text) <= limit else text[:limit] + "\n...[truncated]"


def _render_event(box, ev: dict) -> None:
    if ev["event"] == "start":
        icon = ":material/travel_explore:" if ev["route"] == "AI Gateway Tools" else ":material/database:"
        box.markdown(f"{icon} **{ev['server']}** · `{ev['tool']}` · via {ev['route']}")
        box.json(ev.get("arguments") or {}, expanded=False)
    elif ev.get("ok"):
        with box.expander(f":material/check_circle: `{ev['tool']}` returned in {ev['ms']:,.0f} ms"):
            st.code(_preview(ev.get("result")), language=None, wrap_lines=True)
    else:
        box.error(f"`{ev['tool']}` failed after {ev['ms']:,.0f} ms: {ev.get('error')}")


def _summary(spans) -> dict:
    scope = spans["SCOPE_NAME"]
    return {"model": int((scope == "aigateway/tracing").sum()),
            "tools": int((scope == TOOLS_SCOPE).sum()),
            "client": int(((scope == CLIENT_SCOPE) & (spans["OPERATION"] == "execute_tool")).sum())}


def _render_trace(spans, expect: dict) -> bool:
    """Waterfall plus span counts; True once every expected span has landed."""
    got = _summary(spans)
    c = st.columns(3)
    c[0].metric("Model calls", got["model"], help="Gateway inference spans (scope aigateway/tracing)")
    c[1].metric("Glean calls logged by the gateway", f"{got['tools']} / {expect['tools']}",
                help="'MCP: Glean' spans (scope cortex.tools): client, user, tool, status")
    c[2].metric("Calls with input/output", f"{got['client']} / {expect['client']}",
                help="'MCP' spans the agent sent to the gateway's telemetry endpoint")
    st.altair_chart(span_waterfall(spans), use_container_width=True)
    return got["model"] >= expect["model"] and got["tools"] >= expect["tools"] \
        and got["client"] >= expect["client"]


def render(conn) -> None:
    spec = live_agent.ROUTES["glean"]
    st.caption("A LangChain agent calls **Glean configured in AI Gateway Tools**, through the "
               "gateway's Tools endpoint, exactly as CoCo Desktop does (OAuth as your Snowflake "
               "user, read-only tools). The gateway logs every call; this client also sends "
               "each call's input and output.")

    with st.form("agent_prompt"):
        choice = st.selectbox("Vetted Glean prompt", spec["prompts"] + [CUSTOM])
        custom = st.text_area("Custom question", height=80,
                              help="Used only when 'Custom question...' is selected. The demo "
                                   "Glean tenant indexes internal content: use vetted prompts "
                                   "in front of an audience.")
        c1, c2 = st.columns(2)
        model = c1.selectbox("Model", AGENT_MODELS)
        otel = c2.toggle("Log tool input/output from this client", value=True,
                         help="Off: only the gateway's record of each call, like CoCo today "
                              "(input and output 'Not captured').")
        submitted = st.form_submit_button(":material/smart_toy: Run agent through gateway", type="primary")

    if submitted:
        question = custom.strip() if choice == CUSTOM else choice
        if not question:
            st.warning("Type a question or pick a vetted prompt.")
            st.stop()
        if not tools_oauth.FileTokenStorage("glean").path.exists():
            st.error("No AI Gateway Tools sign-in for Glean yet. Run `./demo.sh tools-login` in a "
                     "terminal once, then run the agent again.")
            st.stop()
        events: list[dict] = []
        box = st.status("Running the agent: Glean through AI Gateway Tools...", expanded=True)

        def on_tool(ev: dict) -> None:
            events.append(ev)
            _render_event(box, ev)

        out = asyncio.run(live_agent.run(question, model=model, route="glean", otel=otel,
                                         on_tool=on_tool, verbose=False))
        n_calls = sum(e["event"] == "start" for e in events)
        if out["error"]:
            box.update(label=f"Agent failed after {n_calls} tool calls", state="error")
        else:
            box.update(label=f"Agent finished: {n_calls} tool calls, {out['llm_calls']} model calls "
                             f"in {out['elapsed_s']:.1f}s", state="complete", expanded=True)
        st.session_state["agent_last"] = {"question": question, "out": out, "events": events,
                                          "otel": otel, "needs_poll": True}
    elif st.session_state.get("agent_last"):
        last = st.session_state["agent_last"]
        with st.status(f"Last run: {len(last['events']) // 2} tool calls", state="complete", expanded=False) as box:
            for ev in last["events"]:
                _render_event(box, ev)

    last = st.session_state.get("agent_last")
    if not last:
        return
    out = last["out"]
    st.code(out["trace_id"], language=None)
    if out["error"]:
        st.error(out["error"])
    else:
        st.markdown(out["answer"])

    starts = [e for e in last["events"] if e["event"] == "start"]
    expect = {"model": max(out["llm_calls"], 1),
              "tools": sum(e["route"] == "AI Gateway Tools" for e in starts),
              "client": len(starts) if last["otel"] else 0}

    st.subheader("Gateway trace")
    st.caption("Model calls land within seconds; the gateway's 'MCP: Glean' records and the "
               "client's 'MCP' input/output spans take about 1-2 minutes.")
    slot = st.empty()
    done = False
    if last["needs_poll"]:
        last["needs_poll"] = False
        deadline = time.time() + POLL_SECONDS
        while True:
            spans = load_trace(conn, out["trace_id"], days=1)
            with slot.container():
                if spans.empty:
                    st.info("Waiting for the first spans...")
                else:
                    done = _render_trace(spans, expect)
            if done or time.time() > deadline:
                break
            time.sleep(POLL_EVERY)
    else:
        spans = load_trace(conn, out["trace_id"], days=1)
        with slot.container():
            if spans.empty:
                st.info("No spans yet.")
            else:
                done = _render_trace(spans, expect)
    if not done and st.button(":material/refresh: Check again"):
        st.rerun()

    st.session_state["explore_trace_id"] = out["trace_id"]
    c1, c2 = st.columns(2)
    c1.page_link("app_pages/tool_calls.py", label="See these calls on MCP tool calls", icon=":material/build:")
    c2.page_link("app_pages/trace_explorer.py", label="Open in Trace explorer", icon=":material/account_tree:")
