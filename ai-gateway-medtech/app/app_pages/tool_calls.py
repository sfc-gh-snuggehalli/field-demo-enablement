import json

import altair as alt
import pandas as pd
import streamlit as st

from trace_queries import load_tool_calls

st.header("MCP tool calls")
st.caption(
    "Every tool call to an MCP server configured in AI Gateway Tools (here, Glean), logged by "
    "the gateway whatever the client: CoCo Desktop, a LangChain agent, or any MCP client. The "
    "gateway records who called which tool, when, and the result status. A client that also "
    "sends its own spans to the gateway adds each call's input and output."
)

conn = st.session_state["conn"]
days = st.session_state.get("lookback", 7)

watch = st.toggle("Watch (refresh every 10 s)", key="tool_calls_watch",
                  help="Re-query every 10 seconds and flag calls that arrive while watching. "
                       "Spans land about 1-2 minutes after the call.")
if not watch:
    st.session_state.pop("tool_calls_baseline", None)


def _show(value):
    if value is None or (isinstance(value, float) and pd.isna(value)):
        return None
    try:
        return json.loads(value)
    except (TypeError, ValueError):
        return value


@st.fragment(run_every=10 if watch else None)
def tool_calls_view():
    calls = load_tool_calls(conn, days, ttl=0 if watch else "2m")
    if calls.empty:
        st.info("No tool calls through AI Gateway Tools in this window yet. Ask CoCo Desktop a "
                "vetted Glean question, run `./demo.sh glean`, or use the Live prompt page.")
        return

    # Calls that arrived since Watch was switched on
    calls = calls.assign(KEY=calls["TRACE_ID"] + ":" + calls["SPAN_ID"].astype(str))
    if watch:
        baseline = st.session_state.setdefault("tool_calls_baseline", set(calls["KEY"]))
        calls["NEW"] = ~calls["KEY"].isin(baseline)
        seen = st.session_state.setdefault("tool_calls_announced", set())
        fresh = set(calls.loc[calls["NEW"], "KEY"]) - seen
        if fresh:
            st.toast(f"{len(fresh)} new tool call{'s' if len(fresh) > 1 else ''}", icon=":material/build:")
            seen |= fresh
    else:
        calls["NEW"] = False

    with st.container(border=True):
        k = st.columns(4)
        k[0].metric("Tool calls", f"{len(calls):,}",
                    delta=f"+{int(calls['NEW'].sum())} new" if calls["NEW"].any() else None)
        k[1].metric("Clients", calls["CLIENT"].nunique())
        k[2].metric("Users", calls["USER_NAME"].nunique())
        k[3].metric("With input/output", int((calls["IO_SOURCE"] == "From the client").sum()))

    chart = calls.groupby(["CLIENT", "TOOL_NAME"]).size().reset_index(name="CALLS")
    st.altair_chart(
        alt.Chart(chart).mark_bar().encode(
            x=alt.X("CALLS:Q", title="Calls"),
            y=alt.Y("TOOL_NAME:N", sort="-x", title="Tool"),
            color=alt.Color("CLIENT:N", title="Client"),
            tooltip=["CLIENT", "TOOL_NAME", "CALLS"],
        ).properties(height=max(120, 40 * chart["TOOL_NAME"].nunique())),
        use_container_width=True,
    )

    st.subheader("Calls")
    table = calls.assign(
        STATUS=calls["STATUS_CODE"].str.replace("STATUS_CODE_", "", regex=False),
    ).sort_values(["NEW", "START_TIMESTAMP"], ascending=False).reset_index(drop=True)
    cols = (["NEW"] if watch else []) + [
        "START_TIMESTAMP", "CLIENT", "USER_NAME", "MCP_SERVER", "TOOL_NAME",
        "DURATION_MS", "STATUS", "IO_SOURCE", "TRACE_ID"]
    event = st.dataframe(
        table[cols], hide_index=True, use_container_width=True, key="tool_calls_table",
        on_select="rerun", selection_mode="single-row",
        column_config={
            "NEW": st.column_config.CheckboxColumn("New", width="small"),
            "START_TIMESTAMP": st.column_config.DatetimeColumn("Time"),
            "DURATION_MS": st.column_config.NumberColumn("Latency (ms)", format="%d"),
            "CLIENT": "Client", "USER_NAME": "User", "MCP_SERVER": "Server",
            "TOOL_NAME": "Tool", "STATUS": "Status", "IO_SOURCE": "Input/output",
        },
    )
    rows = event.selection.rows if event and event.selection else []
    row = table.iloc[rows[0]] if rows and rows[0] < len(table) else table.iloc[0]

    st.subheader(f"{row['MCP_SERVER']} / {row['TOOL_NAME']}")
    st.caption(f"{row['CLIENT']} as {row['USER_NAME']}, {row['DURATION_MS']:,.0f} ms, "
               f"trace {row['TRACE_ID']}")
    if pd.notna(row["SERVER_URL"]) and row["SERVER_URL"]:
        st.code(row["SERVER_URL"], language=None)
    args, result = _show(row["TOOL_ARGUMENTS"]), _show(row["TOOL_RESULT"])
    if args is None and result is None:
        st.info("Input and output not captured: the gateway doesn't record them yet, and this "
                "client doesn't send its own spans. The same call from the LangChain agent "
                "(Live prompt page or `./demo.sh glean`) shows both.")
    else:
        a, r = st.columns(2)
        a.markdown("**Input** (from the client)")
        a.json(args if isinstance(args, (dict, list)) else {"value": args}, expanded=True)
        r.markdown("**Output** (from the client)")
        if isinstance(result, (dict, list)):
            r.json(result, expanded=False)
        else:
            r.text_area("Output", str(result), height=320, label_visibility="collapsed",
                        key=f"tool_result_{row['KEY']}")

    st.session_state["explore_trace_id"] = row["TRACE_ID"]
    st.page_link("app_pages/trace_explorer.py", label="Open the full trace in Trace explorer",
                 icon=":material/account_tree:")


tool_calls_view()
