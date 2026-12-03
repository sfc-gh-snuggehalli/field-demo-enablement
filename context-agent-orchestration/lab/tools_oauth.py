"""OAuth for MCP servers behind AI Gateway Tools, the way CoCo Desktop does it.

Tools servers (Meridian Assist, Glean, ...) live at
  https://<host>/api/v2/aigateways/snowflake/v1/mcp/gateway/v2/profile/default/<server>/mcp
and are OAuth-protected MCP resources. A PAT is rejected there: the client runs the MCP
authorization flow against the gateway's own authorization server (dynamic client registration,
authorization code + PKCE with a browser sign-in as your Snowflake user, then refresh tokens).
The gateway holds the upstream credential (the Glean account, or the Snowflake OAuth grant for
MERIDIAN_PROFILE_MCP) for that user.

The MCP SDK's OAuthClientProvider does the protocol; this module supplies a file token store,
the browser redirect and a loopback callback. The first run opens a browser; later runs reuse or
refresh the cached token silently.

    uv run python lab/tools_oauth.py login snowflake   # sign in once, list the server's tools
    uv run python lab/tools_oauth.py login glean
"""

from __future__ import annotations

import asyncio
import json
import os
import sys
import threading
import webbrowser
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from mcp.client.auth import OAuthClientProvider, TokenStorage
from mcp.shared.auth import OAuthClientInformationFull, OAuthClientMetadata, OAuthToken

CALLBACK_PORT = int(os.environ.get("TOOLS_OAUTH_PORT", "8765"))
REDIRECT_URI = f"http://127.0.0.1:{CALLBACK_PORT}/callback"
TOKEN_DIR = Path(os.path.expanduser(os.environ.get("TOOLS_OAUTH_DIR", "~/.snowflake/context_orch_tools")))


def tools_url(host: str, server: str, profile: str = "default") -> str:
    """Gateway Tools MCP endpoint for one server (its lower-case name as shown in Tools)."""
    return f"https://{host}/api/v2/aigateways/snowflake/v1/mcp/gateway/v2/profile/{profile}/{server}/mcp"


class FileTokenStorage(TokenStorage):
    """Client registration and tokens for one server, in a 0600 JSON file."""

    def __init__(self, server: str):
        TOKEN_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.path = TOKEN_DIR / f"{server}.json"

    def _read(self) -> dict:
        return json.loads(self.path.read_text()) if self.path.exists() else {}

    def _write(self, key: str, value: dict) -> None:
        data = self._read()
        data[key] = value
        self.path.write_text(json.dumps(data))
        os.chmod(self.path, 0o600)

    async def get_tokens(self) -> OAuthToken | None:
        t = self._read().get("tokens")
        return OAuthToken.model_validate(t) if t else None

    async def set_tokens(self, tokens: OAuthToken) -> None:
        self._write("tokens", tokens.model_dump(mode="json", exclude_none=True))

    async def get_client_info(self) -> OAuthClientInformationFull | None:
        c = self._read().get("client")
        return OAuthClientInformationFull.model_validate(c) if c else None

    async def set_client_info(self, client_info: OAuthClientInformationFull) -> None:
        self._write("client", client_info.model_dump(mode="json", exclude_none=True))


class _Callback:
    """One-shot loopback HTTP server that captures ?code=&state= from the redirect."""

    def __init__(self):
        self.result: tuple[str, str | None] | None = None
        self.error: str | None = None
        self.done = threading.Event()
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                q = parse_qs(urlparse(self.path).query)
                if "code" in q:
                    outer.result = (q["code"][0], q.get("state", [None])[0])
                    body = b"Signed in. You can close this tab and return to the terminal."
                else:
                    outer.error = q.get("error_description", q.get("error", ["no code"]))[0]
                    body = f"Sign-in failed: {outer.error}".encode()
                self.send_response(200)
                self.send_header("Content-Type", "text/plain; charset=utf-8")
                self.end_headers()
                self.wfile.write(body)
                outer.done.set()

            def log_message(self, *args):
                pass

        self.server = HTTPServer(("127.0.0.1", CALLBACK_PORT), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    async def wait(self, timeout: float = 300) -> tuple[str, str | None]:
        ok = await asyncio.get_running_loop().run_in_executor(None, self.done.wait, timeout)
        self.server.shutdown()
        if not ok:
            raise TimeoutError("No OAuth redirect within 5 minutes")
        if self.error or not self.result:
            raise RuntimeError(f"OAuth sign-in failed: {self.error}")
        return self.result


def oauth_provider(host: str, server: str, client_name: str = "meridian-tools-agent") -> OAuthClientProvider:
    """httpx.Auth for a Tools server: cached token, refresh, or a browser sign-in."""
    callback: dict[str, _Callback] = {}

    async def redirect(url: str) -> None:
        callback["cb"] = _Callback()  # listen before the browser can redirect back
        print(f"\nSign in to use {server} through AI Gateway Tools (opening your browser):\n{url}\n",
              file=sys.stderr, flush=True)
        webbrowser.open(url)

    async def wait_for_code() -> tuple[str, str | None]:
        return await callback["cb"].wait()

    return OAuthClientProvider(
        server_url=tools_url(host, server),
        client_metadata=OAuthClientMetadata(
            client_name=client_name,
            redirect_uris=[REDIRECT_URI],
            grant_types=["authorization_code", "refresh_token"],
            response_types=["code"],
            token_endpoint_auth_method="none",
        ),
        storage=FileTokenStorage(server),
        redirect_handler=redirect,
        callback_handler=wait_for_code,
    )


async def _login(server: str) -> None:
    from mcp import ClientSession
    from mcp.client.streamable_http import streamablehttp_client

    from snowflake_mcp import account_host

    host = account_host(os.environ["SNOWFLAKE_ACCOUNT"])
    async with streamablehttp_client(tools_url(host, server), auth=oauth_provider(host, server)) as (r, w, _):
        async with ClientSession(r, w) as session:
            await session.initialize()
            tools = await session.list_tools()
            print(f"{server} through AI Gateway Tools: {[t.name for t in tools.tools]}")
            print(f"Token cached in {FileTokenStorage(server).path}")


if __name__ == "__main__":
    if len(sys.argv) < 3 or sys.argv[1] != "login":
        sys.exit("usage: tools_oauth.py login <server>   e.g. login snowflake | login glean")
    asyncio.run(_login(sys.argv[2]))
