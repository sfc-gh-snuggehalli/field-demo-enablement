"""Shared trace queries used by the Live, Trace explorer, MCP tool calls and Experiments pages."""

from __future__ import annotations

import pandas as pd

# Scope names in AGENT_TRACE_TABLE: who emitted the span
GATEWAY_SCOPE = "aigateway/tracing"          # the gateway's own inference spans
TOOLS_SCOPE = "cortex.tools"                  # the gateway's Tools (MCP) spans
CLIENT_SCOPE = "medtech.langchain.agent"      # spans lab/live_agent.py exports (client_otel.py)


def span_kind(scope, operation) -> str:
    """Human label for where a span came from."""
    if scope == GATEWAY_SCOPE:
        return "Gateway: model call"
    if scope == TOOLS_SCOPE:
        return "Gateway: MCP tool call"
    if operation == "execute_tool":
        return "Client: MCP tool call"
    return "Client: agent"


TRACE_DETAIL_SQL = """
SELECT
    TRACE:"span_id"::STRING                                        AS SPAN_ID,
    RECORD:"parent_span_id"::STRING                                AS PARENT_SPAN_ID,
    RECORD:"name"::STRING                                          AS SPAN_NAME,
    SCOPE:"name"::STRING                                           AS SCOPE_NAME,
    RECORD_ATTRIBUTES:"gen_ai.operation.name"::STRING              AS OPERATION,
    START_TIMESTAMP                                                AS SPAN_START,
    TIMESTAMP                                                      AS SPAN_END,
    DATEDIFF('millisecond', START_TIMESTAMP, TIMESTAMP)            AS DURATION_MS,
    DATEDIFF('millisecond', MIN(START_TIMESTAMP) OVER (), START_TIMESTAMP) AS OFFSET_MS,
    RECORD:"status":"code"::STRING                                 AS STATUS_CODE,
    TRY_TO_NUMBER(RECORD_ATTRIBUTES:"http.status_code"::STRING)    AS HTTP_STATUS,
    RECORD_ATTRIBUTES:"gen_ai.request.model"::STRING               AS REQUEST_MODEL,
    TRY_TO_NUMBER(RECORD_ATTRIBUTES:"gen_ai.request.max_tokens"::STRING)  AS MAX_TOKENS,
    TRY_TO_NUMBER(RECORD_ATTRIBUTES:"gen_ai.usage.input_tokens"::STRING)  AS INPUT_TOKENS,
    TRY_TO_NUMBER(RECORD_ATTRIBUTES:"gen_ai.usage.output_tokens"::STRING) AS OUTPUT_TOKENS,
    COALESCE(RESOURCE_ATTRIBUTES:"snow.user.name", RESOURCE_ATTRIBUTES:"user")::STRING AS USER_NAME,
    RECORD_ATTRIBUTES:"gen_ai.agent.name"::STRING                 AS AGENT_NAME,
    RESOURCE_ATTRIBUTES:"snow.ai_gateway.payload_capture"::STRING  AS PAYLOAD_CAPTURE,
    RECORD_ATTRIBUTES:"gen_ai.system_instructions"                 AS SYSTEM_INSTRUCTIONS,
    RECORD_ATTRIBUTES:"gen_ai.input.messages"                      AS INPUT_MESSAGES,
    RECORD_ATTRIBUTES:"gen_ai.output.messages"                     AS OUTPUT_MESSAGES,
    RECORD_ATTRIBUTES:"gen_ai.tool.name"::STRING                   AS TOOL_NAME,
    COALESCE(RECORD_ATTRIBUTES:"snow.mcp.server.id", RECORD_ATTRIBUTES:"mcp.server.name")::STRING AS MCP_SERVER,
    RECORD_ATTRIBUTES:"gen_ai.tool.call.arguments"::STRING         AS TOOL_ARGUMENTS,
    RECORD_ATTRIBUTES:"gen_ai.tool.call.result"::STRING            AS TOOL_RESULT
FROM TABLE(AGENT_TRACE_TABLE('SNOWFLAKE'))
WHERE TIMESTAMP > DATEADD('day', -{days}, CURRENT_TIMESTAMP())
  AND TRACE:"trace_id"::STRING = '{trace_id}'
ORDER BY SPAN_START
"""

# Every MCP tool call in the window, from both sources:
#   - the gateway's Tools spans (any client using a Tools server URL, e.g. CoCo to Glean):
#     server, tool, client, user and timing; no arguments or results yet
#   - spans a client exports itself (lab/live_agent.py): arguments and results included
# Client spans carry no user, so take it from the gateway spans in the same trace.
TOOL_CALLS_SQL = """
WITH spans AS (
    SELECT TRACE:"trace_id"::STRING AS TRACE_ID,
           TRACE:"span_id"::STRING AS SPAN_ID,
           SCOPE:"name"::STRING AS SCOPE_NAME,
           RECORD_ATTRIBUTES:"gen_ai.operation.name"::STRING AS OPERATION,
           START_TIMESTAMP,
           DATEDIFF('millisecond', START_TIMESTAMP, TIMESTAMP) AS DURATION_MS,
           RECORD:"status":"code"::STRING AS STATUS_CODE,
           RECORD_ATTRIBUTES:"gen_ai.tool.name"::STRING AS TOOL_NAME,
           COALESCE(RECORD_ATTRIBUTES:"snow.mcp.server.id", RECORD_ATTRIBUTES:"mcp.server.name")::STRING AS MCP_SERVER,
           COALESCE(RECORD_ATTRIBUTES:"snow.mcp.server.url", RECORD_ATTRIBUTES:"mcp.server.url")::STRING AS SERVER_URL,
           COALESCE(RECORD_ATTRIBUTES:"snow.ai_gateway.client", RESOURCE_ATTRIBUTES:"service.name")::STRING AS CLIENT,
           COALESCE(RESOURCE_ATTRIBUTES:"snow.user.name", RESOURCE_ATTRIBUTES:"user")::STRING AS SPAN_USER,
           RECORD_ATTRIBUTES:"gen_ai.tool.call.arguments"::STRING AS TOOL_ARGUMENTS,
           RECORD_ATTRIBUTES:"gen_ai.tool.call.result"::STRING AS TOOL_RESULT
    FROM TABLE(AGENT_TRACE_TABLE('SNOWFLAKE'))
    WHERE TIMESTAMP > DATEADD('day', -{days}, CURRENT_TIMESTAMP())
)
SELECT TRACE_ID, SPAN_ID, SCOPE_NAME, START_TIMESTAMP, DURATION_MS, STATUS_CODE,
       TOOL_NAME, MCP_SERVER, SERVER_URL, CLIENT,
       COALESCE(SPAN_USER, MAX(SPAN_USER) OVER (PARTITION BY TRACE_ID)) AS USER_NAME,
       TOOL_ARGUMENTS, TOOL_RESULT
FROM spans
QUALIFY OPERATION = 'execute_tool' AND TOOL_NAME IS NOT NULL
ORDER BY START_TIMESTAMP DESC
LIMIT 2000
"""


def load_tool_calls(conn, days: int = 7, ttl="2m") -> pd.DataFrame:
    """One row per MCP tool call the gateway saw (servers configured in AI Gateway Tools).

    The gateway logs every call to a Tools server ("MCP: Glean": client, user, server,
    tool, latency, status). A client that exports its own spans adds the call's input
    and output on a separate span with the same trace_id and tool name, in the same
    order, so pair them by rank. Client spans with no gateway record (calls that never
    went through Tools) are left out.
    """
    spans = conn.query(TOOL_CALLS_SQL.format(days=int(days)), ttl=ttl)
    spans["DURATION_MS"] = pd.to_numeric(spans["DURATION_MS"], errors="coerce")
    spans["SIDE"] = spans["SCOPE_NAME"].map(lambda s: "gateway" if s == TOOLS_SCOPE else "client")
    spans = spans.sort_values("START_TIMESTAMP")
    spans["RN"] = spans.groupby(["TRACE_ID", "TOOL_NAME", "SIDE"]).cumcount()
    keys = ["TRACE_ID", "TOOL_NAME", "RN"]
    gw = spans[spans["SIDE"] == "gateway"].drop(columns="SIDE")
    cl = spans[spans["SIDE"] == "client"][keys + ["TOOL_ARGUMENTS", "TOOL_RESULT"]]
    df = gw.drop(columns=["TOOL_ARGUMENTS", "TOOL_RESULT"]).merge(cl, on=keys, how="left")
    df["IO_SOURCE"] = df["TOOL_ARGUMENTS"].notna().map(
        {True: "From the client", False: "Not captured"})
    return (df.drop(columns="RN").sort_values("START_TIMESTAMP", ascending=False)
            .reset_index(drop=True))


def load_trace(conn, trace_id: str, days: int = 7) -> pd.DataFrame:
    """All spans for one trace_id (no cache: used for live polling)."""
    safe_id = "".join(c for c in trace_id if c.isalnum())
    df = conn.query(TRACE_DETAIL_SQL.format(trace_id=safe_id, days=int(days)), ttl=0)
    for col in ("DURATION_MS", "OFFSET_MS", "INPUT_TOKENS", "OUTPUT_TOKENS",
                "HTTP_STATUS", "MAX_TOKENS"):
        df[col] = pd.to_numeric(df[col], errors="coerce")
    return df


def span_waterfall(df: pd.DataFrame):
    """Altair Gantt of spans relative to trace start."""
    import altair as alt

    plot = df.assign(
        END_MS=df["OFFSET_MS"] + df["DURATION_MS"],
        KIND=[span_kind(s, o) for s, o in zip(df["SCOPE_NAME"], df.get("OPERATION", [None] * len(df)))],
    )
    plot["LABEL"] = plot["SPAN_NAME"].fillna("span") + "  [" + plot["KIND"] + "]"
    return (
        alt.Chart(plot)
        .mark_bar(cornerRadius=3)
        .encode(
            x=alt.X("OFFSET_MS:Q", title="ms from trace start"),
            x2="END_MS:Q",
            y=alt.Y("LABEL:N", sort=None, title=None),
            color=alt.Color("KIND:N", title="Span"),
            tooltip=["SPAN_NAME", "KIND", "STATUS_CODE", "REQUEST_MODEL", "TOOL_NAME", "DURATION_MS",
                     "INPUT_TOKENS", "OUTPUT_TOKENS", "HTTP_STATUS"],
        )
        .properties(height=max(80, 36 * len(plot)))
    )
