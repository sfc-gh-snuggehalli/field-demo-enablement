import { liveAB, monitorAuc } from '@/lib/data';
import { errorResponse } from '@/lib/http';
import { getPersona } from '@/lib/persona';

export const dynamic = 'force-dynamic';

/** Per-version results on labelled live traffic, plus the gateway monitor's hourly AUC. */
export async function GET(request: Request) {
  try {
    const persona = getPersona(new URL(request.url).searchParams.get('persona'));
    const [ab, auc] = await Promise.all([liveAB(persona.thresholds.review), monitorAuc()]);
    return Response.json({ ab, auc, threshold: persona.thresholds.review, window: 'last 24 hours' });
  } catch (e) {
    return errorResponse('monitor', e);
  }
}
