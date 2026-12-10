/** Map server errors to a plain message for the browser; the detail goes to the server log only. */
import { isSarError } from '@snowflake/sar-sdk';

export function errorResponse(scope: string, error: unknown, status = 500) {
  console.error(`[${scope}]`, error);
  let message = 'Something went wrong. Check the server log.';
  if (isSarError(error)) {
    const code = (error.details as { errorCode?: string } | undefined)?.errorCode;
    if (code === '002003') message = 'A demo object is missing or not authorised. Run notebooks 00-04 first.';
    else if (code === '003001') message = 'The app role lacks a privilege on a demo object.';
    else message = `Snowflake error ${code ?? error.code}`;
  } else if (error instanceof Error && /PAT|Gateway|Online service|Ingest|HTTP \d+/.test(error.message)) {
    message = error.message.slice(0, 240);
  }
  return Response.json({ error: message }, { status });
}
