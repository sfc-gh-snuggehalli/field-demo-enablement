import { CommandCenter } from '@/components/cc/command-center';
import { getPersona, PERSONAS } from '@/lib/persona';

export const dynamic = 'force-dynamic';

export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ persona?: string; view?: string }>;
}) {
  const params = await searchParams;
  const persona = getPersona(params.persona);
  return (
    <CommandCenter
      persona={persona}
      personas={PERSONAS.map((p) => ({ id: p.id, label: p.label, audience: p.audience }))}
      initialView={params.view ?? 'decide'}
    />
  );
}
