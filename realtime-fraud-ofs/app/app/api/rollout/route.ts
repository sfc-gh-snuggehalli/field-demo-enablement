import { gatewaySplit, modelVersions, setGatewaySplit, trafficByVersion } from '@/lib/data';
import { errorResponse } from '@/lib/http';

export const dynamic = 'force-dynamic';

export async function GET() {
  try {
    const [versions, gw, traffic] = await Promise.all([modelVersions(), gatewaySplit(), trafficByVersion(30)]);
    return Response.json({ versions, split: gw.split, traffic });
  } catch (e) {
    return errorResponse('rollout', e);
  }
}

/** Shift Gateway traffic between V1 and V2. Clients keep calling the same URL. */
export async function POST(request: Request) {
  try {
    const body = await request.json();
    const v1 = Number(body.v1), v2 = Number(body.v2);
    if (!Number.isInteger(v1) || !Number.isInteger(v2) || v1 + v2 !== 100 || v1 < 0 || v2 < 0) {
      return Response.json({ error: 'Weights must be whole numbers that sum to 100' }, { status: 400 });
    }
    const t0 = performance.now();
    await setGatewaySplit(v1, v2);
    const after = await gatewaySplit();
    return Response.json({ split: after.split, ms: performance.now() - t0 });
  } catch (e) {
    return errorResponse('rollout', e);
  }
}
