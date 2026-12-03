"""Tiny wrapper around the Snowflake CLI (`snow sql`) shared by the lab scripts.

Adapted from the context-eval demo's pattern: every call is one `snow sql --format json`
subprocess on the connection in SNOWFLAKE_DEFAULT_CONNECTION_NAME (written by ./demo.sh setup),
so the scripts need no Python connector and work with any CLI authenticator.
"""
import json
import os
import subprocess
import sys
import tempfile
import time

LAB = os.path.dirname(os.path.abspath(__file__))
DB = "CONTEXT_ORCH_DEMO"
WH = "CONTEXT_ORCH_WH"


class Sf:
    def __init__(self, connection=None, role="SYSADMIN", schema=None):
        self.connection = connection or os.environ.get("SNOWFLAKE_DEFAULT_CONNECTION_NAME")
        self.role = role
        self.schema = schema  # EXECUTE_AI_EVALUATION needs a current schema

    def _base(self):
        cmd = ["snow", "sql", "--format", "json", "--warehouse", WH, "--database", DB]
        if self.connection:
            cmd += ["-c", self.connection]
        if self.role:
            cmd += ["--role", self.role]
        if self.schema:
            cmd += ["--schema", self.schema]
        return cmd

    def _run(self, args, check=True, retries=4):
        last = ""
        for i in range(retries):
            r = subprocess.run(self._base() + args, capture_output=True, text=True)
            out, err = r.stdout.strip(), r.stderr.strip()
            if r.returncode == 0:
                try:
                    return json.loads(out) if out else []
                except json.JSONDecodeError:
                    return out
            last = (out + "\n" + err).strip()
            if "tokens invalid" in last or "Session no longer exists" in last:
                time.sleep(2 + 2 * i)
                continue
            break
        if check:
            sys.exit(f"\nSQL failed:\n{' '.join(args)[:600]}\n{last[-2000:]}")
        return {"error": last}

    def q(self, sql, check=True):
        """One statement -> list of row dicts (or {'error': ...} when check=False)."""
        rows = self._run(["-q", sql], check=check)
        # snow sql returns a list of result sets for multi-statement input; keep the last one.
        if isinstance(rows, list) and rows and isinstance(rows[0], list):
            rows = rows[-1]
        return rows

    def scalar(self, sql, check=True):
        rows = self.q(sql, check=check)
        if isinstance(rows, dict):
            return rows
        return next(iter(rows[0].values())) if rows else None

    def run_text(self, sql):
        with tempfile.NamedTemporaryFile("w", suffix=".sql", delete=False) as t:
            t.write(sql)
        try:
            return self._run(["-f", t.name])
        finally:
            os.unlink(t.name)

    def put_text(self, text, stage_dir, filename):
        d = tempfile.mkdtemp()
        p = os.path.join(d, filename)
        with open(p, "w") as f:
            f.write(text)
        self.q(f"PUT 'file://{p}' '{stage_dir}' AUTO_COMPRESS=FALSE OVERWRITE=TRUE")


def render(text):
    return text.replace("__DB__", DB).replace("__WH__", WH)
