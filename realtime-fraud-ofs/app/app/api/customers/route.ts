import { customers } from '@/lib/data';
import { errorResponse } from '@/lib/http';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  try {
    const q = new URL(request.url).searchParams.get('q');
    const clean = q && /^[A-Za-z0-9_]{1,20}$/.test(q) ? q : null;
    return Response.json({ customers: await customers(clean) });
  } catch (e) {
    return errorResponse('customers', e);
  }
}
