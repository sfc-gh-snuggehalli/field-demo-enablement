/**
 * The programmatic access token (PAT) used for the Online Feature Store REST APIs and the
 * Gateway. Both accept only a PAT or key-pair JWT, never a session token.
 *
 *   local     SNOWFLAKE_PAT, else the file in SNOWFLAKE_PAT_FILE (~/.snowflake/fraud_ofs_pat)
 *   deployed  the Snowflake SECRET mounted as FRAUD_OFS_PAT (app.yml `secrets:`)
 *
 * Server-only. The token is never sent to the browser or logged.
 */
import { readLocalPat, onPlatform } from './platform';
import { snowflake } from './snowflake';

let cached: { pat: string; at: number } | null = null;

// Re-read every few minutes: ./demo.sh pat rotates the token and App Runtime refreshes the mounted
// secret, so a running app picks up the new PAT without a redeploy.
const TTL_MS = 5 * 60 * 1000;

export async function getPat(): Promise<string> {
  if (cached && Date.now() - cached.at < TTL_MS) return cached.pat;
  const pat = onPlatform() ? await snowflake.secrets.getString('FRAUD_OFS_PAT') : readLocalPat();
  if (!pat) {
    throw new Error(
      'No PAT configured. Set SNOWFLAKE_PAT, or write the token to ~/.snowflake/fraud_ofs_pat.',
    );
  }
  cached = { pat: pat.trim(), at: Date.now() };
  return cached.pat;
}
