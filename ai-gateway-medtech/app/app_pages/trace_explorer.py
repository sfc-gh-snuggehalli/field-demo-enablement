import json

import pandas as pd
import streamlit as st

from trace_queries import load_trace, span_kind, span_waterfall

st.header("Trace explorer")

conn = st.session_state["conn"]
df: pd.DataFrame = st.session_state["df"]

recent = (
    df.assign(CONV=df.get("CONVERSATION_ID", pd.Series(index=df.index, dtype=str)).fillna("").astype(str))
    .groupby("TRACE_ID")
    .agg(STARTED=("START_TIMESTAMP", "min"), SPANS=("SPAN_ID", "count"),
         MODEL=("REQUEST_MODEL", "first"), USER=("USER_NAME", "first"),
         CONV=("CONV", "first"),
         ERRORS=("STATUS_CODE", lambda s: (s == "STATUS_CODE_ERROR").sum()))
    .reset_index()
    .sort_values("STARTED", ascending=False)
)
# The optimizer's own calls (diagnose / propose_prompt / judge) carry conversation ids
# optimizer-<role>-<run>, so they can be inspected like any other gateway traffic.
if st.toggle("Optimizer traces only", key="optimizer_traces_only",
             help="Diagnosis, prompt-proposal and judge calls made by this app through the gateway"):
    recent = recent[recent["CONV"].str.startswith("optimizer-")]

default_id = st.session_state.get("explore_trace_id", "")
options = [default_id] if default_id else []
options += [t for t in recent["TRACE_ID"].head(200) if t != default_id]
if not options:
    st.info("No traces in the selected window yet. Run lab/live_agent.py to send one.")
    st.stop()

trace_id = st.selectbox(
    "Trace", options,
    format_func=lambda t: (
        f"{t[:12]}...  " + (
            " | ".join(str(v) for v in recent.loc[recent.TRACE_ID == t,
                       ["MODEL", "SPANS", "USER"]].iloc[0])
            if (recent.TRACE_ID == t).any() else "(live)"
        )
    ),
)

spans = load_trace(conn, trace_id, days=30)
if spans.empty:
    st.warning("No spans found for this trace_id yet.")
    st.stop()

with st.container(border=True):
    k = st.columns(4)
    k[0].metric("Spans", len(spans))
    k[1].metric("Wall time", f"{(spans['OFFSET_MS'] + spans['DURATION_MS']).max():,.0f} ms")
    k[2].metric("Tokens", f"{spans['INPUT_TOKENS'].sum() + spans['OUTPUT_TOKENS'].sum():,.0f}")
    k[3].metric("Errors", int((spans["STATUS_CODE"] == "STATUS_CODE_ERROR").sum()))

st.altair_chart(span_waterfall(spans), use_container_width=True)

gateway_spans = spans["SCOPE_NAME"] == "aigateway/tracing"
agents = spans.loc[gateway_spans, "AGENT_NAME"].dropna().unique()
capture = spans.loc[gateway_spans, "PAYLOAD_CAPTURE"].dropna().unique()
st.caption(
    f"User: {', '.join(spans['USER_NAME'].dropna().unique()) or '-'}  |  "
    f"Agent (baggage): {', '.join(agents) or 'not sent'}  |  "
    f"Payload capture: {', '.join(capture) or '-'}"
)
withheld = "SUPPRESSED_BY_POLICY" in capture


def _parse(v):
    if v is None or (isinstance(v, float) and pd.isna(v)):
        return None
    if isinstance(v, str):
        try:
            return json.loads(v)
        except ValueError:
            return v
    return v


st.subheader("Span payloads")
if withheld:
    st.warning(
        "Content withheld by policy: this user carries a tag listed in "
        "`logging.capture_payload.exclude_tags`, so the gateway logged who, which model, "
        "tokens and latency, but not the prompt or response.",
        icon=":material/shield_lock:",
    )
elif spans["INPUT_MESSAGES"].isna().all() and spans["TOOL_ARGUMENTS"].isna().all():
    st.info(
        "No prompt/response content on these spans. Payload capture records content "
        "only when `logging.capture_payload.request_response: true` is in the gateway spec."
    )
for _, row in spans.iterrows():
    kind = span_kind(row["SCOPE_NAME"], row["OPERATION"])
    label = f"{row['SPAN_NAME']}  [{kind}]  -  {row['DURATION_MS']:,.0f} ms  -  {row['STATUS_CODE']}"
    with st.expander(label):
        if "tool call" in kind:
            st.caption(f"MCP server: {row['MCP_SERVER'] or '-'}  |  tool: {row['TOOL_NAME'] or '-'}")
            if pd.isna(row["TOOL_ARGUMENTS"]) and pd.isna(row["TOOL_RESULT"]):
                twin = spans[(spans["TOOL_NAME"] == row["TOOL_NAME"]) & spans["TOOL_ARGUMENTS"].notna()]
                st.info("Recorded by the gateway as the call passed through Tools: metadata only."
                        + (f" The arguments and result are on the client span `{twin['SPAN_NAME'].iloc[0]}`."
                           if not twin.empty else ""))
                continue
            c1, c2 = st.columns(2)
            c1.markdown("**Arguments**")
            c1.json(_parse(row["TOOL_ARGUMENTS"]) or {}, expanded=True)
            c2.markdown("**Result**")
            res = _parse(row["TOOL_RESULT"])
            if isinstance(res, (dict, list)):
                c2.json(res, expanded=False)
            else:
                c2.text_area("Result", str(res), height=260, label_visibility="collapsed",
                             key=f"res_{row['SPAN_ID']}")
            continue
        c1, c2 = st.columns(2)
        c1.markdown("**Input**")
        sys_i = _parse(row["SYSTEM_INSTRUCTIONS"])
        if sys_i:
            c1.json(sys_i, expanded=False)
        c1.json(_parse(row["INPUT_MESSAGES"]) or {}, expanded=True)
        c2.markdown("**Output**")
        c2.json(_parse(row["OUTPUT_MESSAGES"]) or {}, expanded=True)
