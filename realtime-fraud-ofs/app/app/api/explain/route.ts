import { errorResponse } from '@/lib/http';
import { endpoints, explain } from '@/lib/realtime';

export const dynamic = 'force-dynamic';

/** SHAP contributions for a scored record, computed on the warehouse with the same model version. */
export async function POST(request: Request) {
  try {
    const body = await request.json();
    const version = body.version === 'V2' ? 'V2' : 'V1';
    const ep = await endpoints();
    const record: Record<string, number> = {};
    for (const c of ep.inputCols) {
      const v = Number(body.record?.[c]);
      record[c] = Number.isFinite(v) ? v : 0;
    }
    const { contributions, ms } = await explain(record, version);
    const top = Object.entries(contributions)
      .sort((a, b) => Math.abs(b[1]) - Math.abs(a[1]))
      .slice(0, 8)
      .map(([feature, value]) => ({ feature, value, input: record[feature] ?? null }));
    return Response.json({ version, top, ms });
  } catch (e) {
    return errorResponse('explain', e);
  }
}
