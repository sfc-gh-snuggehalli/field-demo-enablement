import { decide, VIEWS, type Txn } from '@/lib/catalog';
import { errorResponse } from '@/lib/http';
import { getPersona } from '@/lib/persona';
import { buildRecord, endpoints, ingest, readFeatures, score, toEvent } from '@/lib/realtime';

export const dynamic = 'force-dynamic';

function parseTxn(raw: unknown): Txn | null {
  const t = raw as Record<string, unknown>;
  const amount = Number(t?.amount), hour = Number(t?.hour);
  if (!Number.isFinite(amount) || amount <= 0 || amount > 1_000_000) return null;
  if (!Number.isInteger(hour) || hour < 0 || hour > 23) return null;
  return { amount, hour, cardPresent: Boolean(t.cardPresent), international: Boolean(t.international) };
}

/**
 * Score one transaction end to end:
 *   1. read the customer's features from every online view (parallel REST calls)
 *   2. score through the Gateway (TRANSACTION_ID rides along as an extra column)
 *   3. optionally stream the event into the feature store, so the next score sees it
 * Scoring happens before ingest, matching how the model was trained (features as of
 * just before the transaction).
 */
export async function POST(request: Request) {
  try {
    const body = await request.json();
    const customerId = String(body.customerId ?? '');
    if (!/^[A-Za-z0-9_]{1,40}$/.test(customerId)) return Response.json({ error: 'Invalid customer id' }, { status: 400 });
    const txn = parseTxn(body.txn);
    if (!txn) return Response.json({ error: 'Invalid transaction' }, { status: 400 });
    const persona = getPersona(body.persona);

    const ep = await endpoints();
    const now = new Date();
    const txnId = `CC_${now.getTime()}_${Math.random().toString(36).slice(2, 7)}`;

    const t0 = performance.now();
    const { features, reads, totalMs } = await readFeatures([customerId]);
    const record = buildRecord(ep.inputCols, features[0], txn, now);
    const scored = await score([record], [txnId]);
    const decisionMs = performance.now() - t0;
    const prob = scored.probs[0] ?? 0;

    let ingested: Awaited<ReturnType<typeof ingest>> | null = null;
    if (body.ingest) ingested = await ingest([toEvent(customerId, txnId, txn, now)]);

    const byView = VIEWS.filter((v) => ep.views.includes(v.name)).map((v) => {
      const read = reads.find((r) => r.view === v.name);
      return {
        view: v.name,
        kind: v.kind,
        freshness: v.freshness,
        clientMs: read?.clientMs ?? null,
        serverMs: read?.serverMs ?? null,
        error: read?.error ?? null,
        values: Object.fromEntries(v.show.map((c) => [c, features[0][c] ?? null])),
      };
    });

    return Response.json({
      txnId,
      customerId,
      prob,
      decision: decide(prob, persona.thresholds),
      record,
      views: byView,
      timings: {
        featuresMs: totalMs,
        scoreMs: scored.ms,
        decisionMs,
        ingestMs: ingested?.ms ?? null,
        ingestServerMs: ingested?.serverMs ?? null,
        serverFeatureMs: Math.max(0, ...reads.map((r) => r.serverMs ?? 0)),
      },
      scoredAt: now.toISOString(),
    });
  } catch (e) {
    return errorResponse('score', e);
  }
}
