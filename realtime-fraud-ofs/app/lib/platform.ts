/** Where the app is running, and the local PAT file. Server-only, no Snowflake imports. */
import { existsSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

/** True inside Snowflake (SPCS or Serverless), where the platform mounts a session token. */
export function onPlatform(): boolean {
  return existsSync('/snowflake/session/token');
}

export function readLocalPat(): string | null {
  if (process.env.SNOWFLAKE_PAT) return process.env.SNOWFLAKE_PAT.trim();
  const file = process.env.SNOWFLAKE_PAT_FILE ?? join(homedir(), '.snowflake', 'fraud_ofs_pat');
  try {
    // Local-only path; keep it out of the build's file tracing.
    return readFileSync(/* turbopackIgnore: true */ file, 'utf8').trim() || null;
  } catch {
    return null;
  }
}
