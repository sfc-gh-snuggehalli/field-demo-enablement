import { decide, type Txn } from '@/lib/catalog';
import { customerPool, writeLabels } from '@/lib/data';
import { errorResponse } from '@/lib/http';
import { getPersona } from '@/lib/persona';
import { buildRecord, endpoints, ingest, readFeatures, score, toEvent } from '@/lib/realtime';

export const dynamic = 'force-dynamic';

const pick = <T,>(xs: T[]) => xs[Math.floor(Math.random() * xs.length)];
const lognormal = (mu: number, sigma: number) =>
  Math.exp(mu + sigma * Math.sqrt(-2 * Math.log(1 - Math.random())) * Math.cos(2 * Math.PI * Math.random()));

/** Synthetic live traffic with the same shape as the training data generator. */
function synthTxn(fraud: boolean): Txn {
  if (fraud) {
    return {
      amount: Math.round((250 + Math.random() * 2600) * 100) / 100,
      hour: Math.random() < 0.6 ? pick([0, 1, 2, 3, 4, 23]) : 8 + Math.floor(Math.random() * 14),
      cardPresent: Math.random() < 0.25,
      international: Math.random() < 0.45,
    };
  }
  return {
    amount: Math.round(Math.min(lognormal(3.9, 0.7), 1800) * 100) / 100,
    hour: Math.random() < 0.05 ? pick([0, 1, 23]) : 8 + Math.floor(Math.random() * 14),
    cardPresent: Math.random() < 0.8,
    international: Math.random() < 0.05,
  };
}

/**
 * One tick of the live feed: up to 10 events scored in one Gateway call, then streamed into
 * the feature store, with their simulated labels written to the ground-truth table so the
 * monitor can compare versions on precision and recall.
 */
export async function POST(request: Request) {
  try {
    const body = await request.json().catch(() => ({}));
    const count = Math.max(1, Math.min(10, Math.floor(Number(body.count) || 5)));
    const fraudRate = Math.max(0, Math.min(0.6, Number(body.fraudRate) || 0.1));
    const persona = getPersona(body.persona);

    const [ep, pool] = await Promise.all([endpoints(), customerPool()]);
    const now = Date.now();
    const events = Array.from({ length: count }, (_, i) => {
      const fraud = Math.random() < fraudRate;
      const customerId = fraud && pool.risky.length ? pick(pool.risky) : pick(pool.ids);
      const at = new Date(now - (count - i) * 1000); // distinct timestamps per tick
      return { fraud, customerId, txn: synthTxn(fraud), at, id: `FEED_${now}_${i}` };
    });

    const t0 = performance.now();
    const { features, totalMs } = await readFeatures(events.map((e) => e.customerId));
    const records = events.map((e, i) => buildRecord(ep.inputCols, features[i], e.txn, e.at));
    const scored = await score(records, events.map((e) => e.id));
    const decisionMs = performance.now() - t0;

    const ingested = await ingest(events.map((e) => toEvent(e.customerId, e.id, e.txn, e.at)));
    // Labels are for the monitor, not the decision: write them off the request path.
    writeLabels(events.map((e) => ({ id: e.id, isFraud: e.fraud })), 'app_live_feed').catch((err) =>
      console.error('[feed] label write failed', err),
    );

    return Response.json({
      rows: events.map((e, i) => {
        const prob = scored.probs[i] ?? 0;
        return {
          id: e.id,
          customerId: e.customerId,
          at: e.at.toISOString(),
          ...e.txn,
          prob,
          decision: decide(prob, persona.thresholds),
          isFraud: e.fraud,
        };
      }),
      timings: { featuresMs: totalMs, scoreMs: scored.ms, decisionMs, ingestMs: ingested.ms, batch: count },
    });
  } catch (e) {
    return errorResponse('feed', e);
  }
}
