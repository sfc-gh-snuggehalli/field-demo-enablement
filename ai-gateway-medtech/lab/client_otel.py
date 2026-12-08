"""Export the agent's own OpenTelemetry spans to the Cortex AI Gateway.

The gateway records one span per request it serves. A client can also export
its own spans to <gateway>/telemetry/v1/traces (enable_client_telemetry in the
gateway spec, setup.sql section 7). They land in AGENT_TRACE_TABLE next to the
gateway's spans and share its trace_id when the client sends traceparent.

live_agent.py uses this to record each MCP tool call with its arguments and
result, which the gateway's own Tools spans don't capture yet.
"""

from __future__ import annotations

import json
from urllib.parse import quote

from opentelemetry import trace
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor

SERVICE_NAME = "medtech-field-agent"
SCOPE_NAME = "medtech.langchain.agent"
# Records are capped at 1 MB in the event table; keep each payload well under it
MAX_ATTR_CHARS = 32_000

_provider: TracerProvider | None = None


def telemetry_endpoint(host: str) -> str:
    return f"https://{host}/api/v2/aigateways/SNOWFLAKE/telemetry/v1/traces"


def setup_tracer(host: str, pat: str) -> trace.Tracer:
    """A tracer that exports to the gateway with the PAT.

    The provider isn't registered globally: the Trace Analyzer runs the agent many
    times in one process, and OpenTelemetry allows setting the global provider once.
    """
    global _provider
    _provider = TracerProvider(resource=Resource.create({"service.name": SERVICE_NAME}))
    _provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter(
        endpoint=telemetry_endpoint(host), headers={"Authorization": f"Bearer {pat}"})))
    return _provider.get_tracer(SCOPE_NAME)


def shutdown() -> None:
    """Flush buffered spans and release the exporter; call at the end of each turn."""
    global _provider
    if _provider is not None:
        _provider.force_flush()
        _provider.shutdown()
        _provider = None


def traceparent(span: trace.Span) -> str:
    """W3C traceparent for a span, so gateway spans join the client's trace."""
    ctx = span.get_span_context()
    return f"00-{ctx.trace_id:032x}-{ctx.span_id:016x}-01"


def payload(value) -> str:
    """JSON-encode a tool argument or result and truncate it for an attribute."""
    text = value if isinstance(value, str) else json.dumps(value, default=str)
    return text if len(text) <= MAX_ATTR_CHARS else text[:MAX_ATTR_CHARS] + "...[truncated]"


def baggage(agent_id: str, agent_name: str, version: str = "2026-12", **extra: str) -> str:
    """W3C baggage header value that names the calling agent on the gateway's spans.

    The gateway records gen_ai.agent.id / .name / .version under those names in
    record_attributes, and any other key as http.request.header.baggage.<key>.
    Values are percent-encoded; the gateway decodes them.
    """
    entries = {"gen_ai.agent.id": agent_id, "gen_ai.agent.name": agent_name,
               "gen_ai.agent.version": version, **extra}
    return ",".join(f"{k}={quote(str(v), safe='')}" for k, v in entries.items())
