"""Serve the report and run replay scenarios live against the agent.

  ./demo.sh live [--port 8765]

Opens http://127.0.0.1:<port>/ with the same report as report/index.html, plus a
"Run live" button on the replay page. A live run streams the agent's events as
they arrive, turns them into the same steps the recorder writes (lab/replay_steps.py)
and sends each new step to the browser as a server-sent event.

Safety: binds to 127.0.0.1 only, serves files from report/ only, and runs only the
scenario ids defined in lab/scenarios.yaml (no free-text questions or personas).
"""
from __future__ import annotations

import argparse
import json
import threading
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import basinview as bv
import record
import replay_steps as rs

REPORT_DIR = bv.MODULE_DIR / "report"
SCENARIOS = {s["id"]: s for s in record.load_scenarios()["scenarios"]}
RUN_LOCK = threading.Lock()  # one live run at a time: scenarios change a user setting


class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(REPORT_DIR), **kwargs)

    def log_message(self, fmt, *args):
        pass

    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/api/run":
            return self.run_scenario(parse_qs(url.query).get("id", [""])[0])
        return super().do_GET()

    def send_event(self, name: str, data) -> None:
        self.wfile.write(f"event: {name}\ndata: {json.dumps(data, default=str)}\n\n".encode())
        self.wfile.flush()

    def run_scenario(self, sid: str):
        sc = SCENARIOS.get(sid)
        if not sc:
            self.send_error(404, "unknown scenario")
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()
        if not RUN_LOCK.acquire(blocking=False):
            self.send_event("failed", {"error": "Another live run is in progress. Try again when it finishes."})
            return
        try:
            self._stream(sc)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as e:  # report the failure to the page instead of a dead stream
            try:
                self.send_event("failed", {"error": str(e)[:400]})
            except OSError:
                pass
        finally:
            RUN_LOCK.release()

    def _stream(self, sc: dict):
        p = bv.PERSONAS[sc["persona"]]
        persona = record.persona_dict(sc["persona"])
        view = dict(sc)
        if sc.get("asked_by"):
            asker = bv.PERSONAS[sc["asked_by"]]
            view.update(asked_by_name=asker.name, asked_by_title=asker.title)
        sent = 0
        events: list[dict] = []

        def push(run: dict, final: bool = False, limit: int | None = None):
            nonlocal sent
            steps = rs.build_steps(view, persona, run, final=final)[:limit]
            for st in steps[sent:]:
                self.send_event("step", st)
            sent = max(sent, len(steps))

        base = {"status": 200, "summary": bv.summarize(events=[]), "secondary_roles": sc.get("secondary_roles")}
        push(base, limit=2)  # question and identity: known before the agent answers

        if sc.get("secondary_roles"):
            record.set_secondary_roles(p.user, sc["secondary_roles"])
        since = int(time.time() * 1000) - 5000
        try:
            if sc.get("via") == "mcp":
                r = bv.run_mcp(p, sc["question"], tool=sc.get("mcp_tool", bv.MCP_TOOL))
                summary = bv.summarize(agent_response=r["agent_response"]) if r.get("agent_response") else bv.summarize(events=[])
            else:
                def on_event(ev, data, t):
                    events.append({"event": ev, "data": data, "t": t})
                    if ev in ("response.warning", "response.tool_result"):
                        push({**base, "summary": bv.summarize(events=events)})
                r = bv.run_agent(p, sc["question"], agent=sc.get("agent", "main"), on_event=on_event)
                summary = bv.summarize(events=r["events"])
        finally:
            if sc.get("secondary_roles") == "all":
                record.set_secondary_roles(p.user, "none")

        run = {"status": r["status"], "error": r.get("error"), "elapsed_ms": r["elapsed_ms"], "summary": summary,
               "secondary_roles": sc.get("secondary_roles")}
        run["history"] = record.history_for(p.user, since) if r["status"] == 200 else []
        bv.fill_sql_from_history(summary, run["history"])
        for h in run["history"]:
            h.pop("query_text", None)
        final = record.assemble(sc, run)
        for st in final["steps"][sent:]:
            self.send_event("step", st)
        self.send_event("done", {k: final[k] for k in ("steps", "trace", "checks", "passed", "facts", "elapsed_ms")})


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", type=int, default=8765)
    a = ap.parse_args()
    srv = ThreadingHTTPServer(("127.0.0.1", a.port), Handler)
    print(f"Report with live runs: http://127.0.0.1:{a.port}/#replay   (Ctrl+C to stop)")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
