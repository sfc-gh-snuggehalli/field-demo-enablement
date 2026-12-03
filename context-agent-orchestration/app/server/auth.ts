// One auth helper for the Agent API (via the SDK) and the SQL API (raw fetch).
//  - SPCS / App Runtime: OAuth token read from /snowflake/session/token on every request
//    (it rotates), against https://$SNOWFLAKE_HOST. With CALLERS_RIGHTS=true the token is
//    "<service token>.<Sf-Context-Current-User-Token>".
//  - Local: PAT (SNOWFLAKE_PAT or SNOWFLAKE_PAT_FILE) or key-pair JWT (SNOWFLAKE_PRIVATE_KEY_PATH).
//    A persona (PERSONA_PAT_FILES, server/targets.ts) swaps in that persona user's PAT, so the
//    agent, its subagents and the SQL API all see the persona's grants.
import { createHash, createPrivateKey, createPublicKey, sign } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
// SDK 1.0.0: the low-level REST resources (agent, runs, threads, feedback) live on the /api entry.
import { CallableAuth, CortexAgentClient, OAuthAuth, PatAuth, type Authenticator } from "@snowflake/cortex-agent-sdk/api";
import { config } from "./config";
import { personaPat } from "./targets";

export const SPCS_TOKEN_PATH = "/snowflake/session/token";
// App Runtime mounts the app.yml secret `MCP_PAT` (TYPE = PASSWORD: username + PAT) as files, and
// rewrites them when the secret changes, so they are read on every request. The env vars are the
// fallback the SAR runtime also sets.
const MCP_PAT_DIRS = ["/secrets/MCP_PAT", "/secrets/mcp_pat"];

export function inSnowflakeRuntime(): boolean {
  return existsSync(SPCS_TOKEN_PATH);
}

function readPat(): string | undefined {
  const e = process.env;
  if (e.SNOWFLAKE_PAT) return e.SNOWFLAKE_PAT.trim();
  if (e.SNOWFLAKE_PAT_FILE && existsSync(e.SNOWFLAKE_PAT_FILE)) return readFileSync(e.SNOWFLAKE_PAT_FILE, "utf8").trim();
  return undefined;
}

function b64url(b: Buffer | string): string {
  return Buffer.from(b).toString("base64url");
}

/** Key-pair JWT per Snowflake docs (iss = ACCOUNT.USER.SHA256:<fp>, 59 min lifetime). */
function keyPairJwt(): string {
  const cfg = config();
  const pem = readFileSync(process.env.SNOWFLAKE_PRIVATE_KEY_PATH!, "utf8");
  const key = createPrivateKey({ key: pem, passphrase: process.env.SNOWFLAKE_PRIVATE_KEY_PASSPHRASE });
  const der = createPublicKey(key).export({ type: "spki", format: "der" });
  const fp = "SHA256:" + createHash("sha256").update(der).digest("base64");
  const acct = cfg.account.toUpperCase().split(".")[0];
  const user = (cfg.user ?? "").toUpperCase();
  const now = Math.floor(Date.now() / 1000);
  const head = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const body = b64url(JSON.stringify({ iss: `${acct}.${user}.${fp}`, sub: `${acct}.${user}`, iat: now, exp: now + 3540 }));
  const sig = sign("RSA-SHA256", Buffer.from(`${head}.${body}`), key);
  return `${head}.${body}.${b64url(sig)}`;
}

/** The persona PAT the deployed app uses for the MCP endpoint, which rejects the App Runtime
 * session token. Undefined locally or when the secret is not mounted. */
export function runtimeMcpCredential(): { user: string; pat: string } | undefined {
  if (!inSnowflakeRuntime()) return undefined;
  for (const dir of MCP_PAT_DIRS) {
    if (!existsSync(`${dir}/password`)) continue;
    const pat = readFileSync(`${dir}/password`, "utf8").trim();
    const user = existsSync(`${dir}/username`) ? readFileSync(`${dir}/username`, "utf8").trim() : "";
    if (pat) return { user, pat };
  }
  const e = process.env;
  const pat = e.SNOWFLAKE_SECRET_MCP_PAT_PASSWORD?.trim();
  return pat ? { user: e.SNOWFLAKE_SECRET_MCP_PAT_USERNAME?.trim() ?? "", pat } : undefined;
}

export function baseUrl(): string {
  const cfg = config();
  if (cfg.host) return `https://${cfg.host}`;
  return `https://${cfg.account.toLowerCase()}.snowflakecomputing.com`;
}

/** Where PAT calls go. Inside App Runtime a PAT is refused on the internal SNOWFLAKE_HOST (the
 * service cannot enable custom credentials), so they go out through the app's EAI to the public
 * host in SNOWFLAKE_PUBLIC_HOST. */
export function patBaseUrl(): string {
  const pub = process.env.SNOWFLAKE_PUBLIC_HOST?.trim();
  return inSnowflakeRuntime() && pub ? `https://${pub}` : baseUrl();
}

/** Builds the authenticator for one request. `callerToken` comes from the ingress header. */
export function authenticator(callerToken?: string, persona?: string): Authenticator {
  if (inSnowflakeRuntime()) {
    return new OAuthAuth(() => {
      const svc = readFileSync(SPCS_TOKEN_PATH, "utf8").trim();
      return config().callersRights && callerToken ? `${svc}.${callerToken}` : svc;
    });
  }
  const pat = personaPat(persona) ?? readPat();
  if (pat) return new PatAuth(pat);
  if (process.env.SNOWFLAKE_PRIVATE_KEY_PATH) return new CallableAuth(keyPairJwt, "KEYPAIR_JWT");
  throw new Error("No Snowflake credentials: set SNOWFLAKE_PAT, SNOWFLAKE_PAT_FILE or SNOWFLAKE_PRIVATE_KEY_PATH (or run inside SPCS/App Runtime).");
}

export function agentClient(callerToken?: string, persona?: string): CortexAgentClient {
  return new CortexAgentClient({ baseUrl: baseUrl(), auth: authenticator(callerToken, persona) });
}

export async function authHeaders(callerToken?: string, persona?: string, pat?: string): Promise<Record<string, string>> {
  return (pat ? new PatAuth(pat) : authenticator(callerToken, persona)).getAuthHeaders();
}
