import { Router } from 'express';
import { z } from 'zod';
import { requireAuth, sb } from '../lib/auth.js';
import { check, HttpError } from '../lib/supabase.js';

export const accountsRouter = Router();
accountsRouter.use(requireAuth);

const id = z.coerce.number().int().positive();
const kind = z.enum(['cuenta', 'tarjeta']);
const name = z.string().trim().min(1, 'Escribe un nombre').max(60);

/** Cuentas y tarjetas del usuario (por nombre), con su nº de cargos. */
accountsRouter.get('/', async (req, res) => {
  const client = sb(req);
  const [accounts, months] = await Promise.all([
    client.from('accounts').select('id, name, kind, created_at').order('name'),
    client.from('months').select('account_id, transactions'),
  ]);
  const counts = new Map<number, number>();
  for (const m of check(months, 500) as { account_id: number; transactions: number }[]) {
    counts.set(Number(m.account_id), (counts.get(Number(m.account_id)) ?? 0) + m.transactions);
  }
  const rows = check(accounts, 500) as { id: number; name: string; kind: string }[];
  res.json(rows.map((a) => ({ ...a, transactions: counts.get(Number(a.id)) ?? 0 })));
});

accountsRouter.post('/', async (req, res) => {
  const body = z.object({ name, kind }).parse(req.body);
  const created = check(await sb(req).from('accounts').insert(body).select('id, name, kind, created_at').single()) as object;
  res.status(201).json({ ...created, transactions: 0 });
});

/** Editar nombre o tipo. El tipo solo se puede cambiar sin cargos: cuentas y tarjetas guardan los suyos en tablas distintas. */
accountsRouter.patch('/:id', async (req, res) => {
  const body = z.object({ name: name.optional(), kind: kind.optional() }).parse(req.body);
  const accountId = id.parse(req.params.id);
  const client = sb(req);
  if (body.kind) {
    const current = check(await client.from('accounts').select('kind').eq('id', accountId).maybeSingle()) as { kind: string } | null;
    if (!current) throw new HttpError(404, 'Cuenta o tarjeta no encontrada');
    if (current.kind !== body.kind) {
      const months = check(await client.from('months').select('transactions').eq('account_id', accountId)) as { transactions: number }[];
      if (months.some((m) => m.transactions > 0)) {
        throw new HttpError(409, 'No se puede cambiar el tipo de una cuenta o tarjeta que ya tiene cargos');
      }
    }
  }
  const updated = check(
    await client.from('accounts').update(body).eq('id', accountId).select('id, name, kind, created_at').maybeSingle(),
  );
  if (!updated) throw new HttpError(404, 'Cuenta o tarjeta no encontrada');
  res.json(updated);
});

/** Borra la cuenta o tarjeta y todos sus cargos. */
accountsRouter.delete('/:id', async (req, res) => {
  check(await sb(req).from('accounts').delete().eq('id', id.parse(req.params.id)));
  res.status(204).end();
});
