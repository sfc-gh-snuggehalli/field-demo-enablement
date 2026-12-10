import { GATEWAY, FQ_ML } from '@/lib/catalog';
import { gatewaySplit, latencyBenchmark, modelVersions, platformStatus } from '@/lib/data';
import { errorResponse } from '@/lib/http';
import { endpoints } from '@/lib/realtime';

export const dynamic = 'force-dynamic';

/** Live status of every object the demo depends on, plus versions and the current split. */
export async function GET() {
  try {
    const [status, versions, gw, bench, ep] = await Promise.all([
      platformStatus(),
      modelVersions(),
      gatewaySplit(),
      latencyBenchmark(),
      endpoints().catch(() => null),
    ]);
    return Response.json({
      ...status,
      versions,
      gateway: { name: `${FQ_ML}.${GATEWAY}`, split: gw.split, provisioned: Boolean(gw.url) },
      modelInputs: ep?.inputCols.length ?? 0,
      onlineViews: ep?.views ?? [],
      benchmark: bench,
      checkedAt: new Date().toISOString(),
    });
  } catch (e) {
    return errorResponse('overview', e);
  }
}
