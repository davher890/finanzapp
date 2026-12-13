import { Router } from 'express';
import multer from 'multer';
import { z } from 'zod';
import { requireAuth, sb } from '../lib/auth.js';
import { accountId, accountKind, requireAccount } from '../lib/account.js';
import { check, HttpError } from '../lib/supabase.js';
import {
  loadCategories,
  loadCategorized,
  loadTransactions,
  rowToTransaction,
  toStoredAmount,
  TX_COLUMNS,
  txTable,
  type AccountKind,
} from '../lib/data.js';
import { categorize } from '../lib/categorize.js';
import { parseTransactionsWorkbook } from '../lib/excel.js';
import { normalizeCharge, splitNewCharges, type ChargeKeyFields } from '../lib/dedupe.js';
import type { SupabaseClient } from '@supabase/supabase-js';

export const transactionsRouter = Router();
transactionsRouter.use(requireAuth, requireAccount);

const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: 4 * 1024 * 1024 } });
const id = z.coerce.number().int().positive();
const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Fecha en formato YYYY-MM-DD');
const monthParam = z.string().regex(/^\d{4}-\d{2}$/, 'Mes en formato YYYY-MM');

const transactionInput = z.object({
  date: isoDate,
  movement: z.string().trim().min(1).max(200),
  details: z.string().trim().max(500).nullish().transform((v) => v || null),
  amount: z.number().refine((n) => n !== 0, 'El importe no puede ser 0'),
  balance: z.number().nullish().transform((v) => v ?? null),
});

function monthRange(month: string) {
  const [y, m] = month.split('-').map(Number);
  const last = new Date(Date.UTC(y, m, 0)).getUTCDate();
  return { from: `${month}-01`, to: `${month}-${String(last).padStart(2, '0')}` };
}

/** Listado de cargos de la cuenta (opcionalmente de un mes), con su categoría calculada. */
transactionsRouter.get('/', async (req, res) => {
  const month = req.query.month ? monthParam.parse(req.query.month) : undefined;
  const { transactions } = await loadCategorized(sb(req), { ...(month ? monthRange(month) : {}), accountId: accountId(req), kind: accountKind(req) });
  res.json(transactions);
});

const duplicateMessage = (kind: AccountKind) =>
  kind === 'tarjeta'
    ? 'Ese cargo ya existe (misma fecha, movimiento, más datos, importe y saldo)'
    : 'Ese cargo ya existe (misma fecha, importe y saldo)';
const isUniqueViolation = (e: { code?: string } | null) => e?.code === '23505';

/** Busca un cargo igual (misma clave única, que depende del tipo de cuenta; ver dedupe.ts) en la cuenta. */
async function findCharge(client: SupabaseClient<any, any, any>, account: number, kind: AccountKind, t: ChargeKeyFields) {
  let q = client.from(txTable(kind)).select('id').eq('account_id', account).eq('date', t.date).eq('amount', t.amount);
  q = t.balance == null ? q.is('balance', null) : q.eq('balance', t.balance);
  if (kind === 'tarjeta') {
    q = q.eq('movement', t.movement);
    q = t.details == null ? q.is('details', null) : q.eq('details', t.details);
  }
  return (check(await q.limit(1), 500) ?? [])[0] as { id: number } | undefined;
}

/** Los importes de la API llevan signo real (− gasto, + ingreso); en una tarjeta se guardan cambiados de signo. */
transactionsRouter.post('/', async (req, res) => {
  const input = transactionInput.parse(req.body);
  const body = normalizeCharge({ ...input, amount: toStoredAmount(input.amount, accountKind(req)) });
  const client = sb(req);
  const account = accountId(req);
  if (await findCharge(client, account, accountKind(req), body)) throw new HttpError(409, duplicateMessage(accountKind(req)));
  const insert = await client
    .from(txTable(accountKind(req)))
    .insert({ ...body, account_id: account, source: 'manual' })
    .select(TX_COLUMNS)
    .single();
  if (isUniqueViolation(insert.error)) throw new HttpError(409, duplicateMessage(accountKind(req)));
  const created = check(insert) as any;
  const [categorized] = categorize([rowToTransaction(created)], await loadCategories(client));
  res.status(201).json(categorized);
});

transactionsRouter.patch('/:id', async (req, res) => {
  const body = transactionInput.partial().parse(req.body);
  if (body.amount != null) body.amount = toStoredAmount(body.amount, accountKind(req));
  const result = await sb(req)
    .from(txTable(accountKind(req)))
    .update(body)
    .eq('id', id.parse(req.params.id))
    .eq('account_id', accountId(req))
    .select(TX_COLUMNS)
    .maybeSingle();
  if (isUniqueViolation(result.error)) throw new HttpError(409, duplicateMessage(accountKind(req)));
  const updated = check(result) as any;
  if (!updated) throw new HttpError(404, 'Cargo no encontrado');
  res.json(rowToTransaction(updated));
});

/**
 * Cambia la categoría de un cargo concreto (sin tocar los conceptos).
 * category_id = null quita la categoría manual y el cargo vuelve a clasificarse por sus conceptos.
 */
transactionsRouter.put('/:id/category', async (req, res) => {
  const { category_id } = z.object({ category_id: id.nullable() }).parse(req.body);
  const client = sb(req);
  const categories = await loadCategories(client);
  if (category_id != null && !categories.some((c) => c.id === category_id)) {
    throw new HttpError(404, 'Categoría no encontrada');
  }
  const updated = check(
    await client
      .from(txTable(accountKind(req)))
      .update({ category_override_id: category_id })
      .eq('id', id.parse(req.params.id))
      .eq('account_id', accountId(req))
      .select(TX_COLUMNS)
      .maybeSingle(),
  ) as any;
  if (!updated) throw new HttpError(404, 'Cargo no encontrado');
  const [categorized] = categorize([rowToTransaction(updated)], categories);
  res.json(categorized);
});

transactionsRouter.delete('/:id', async (req, res) => {
  check(await sb(req).from(txTable(accountKind(req))).delete().eq('id', id.parse(req.params.id)).eq('account_id', accountId(req)));
  res.status(204).end();
});

type Charge = ChargeKeyFields;

/**
 * Inserta los cargos por lotes. Si un lote choca con la restricción única (p. ej. dos subidas
 * a la vez), se reintenta fila a fila y las que ya existen se cuentan como existentes.
 */
async function insertCharges(client: SupabaseClient<any, any, any>, account: number, kind: AccountKind, rows: Charge[]) {
  const table = txTable(kind);
  let inserted = 0;
  let conflicts = 0;
  for (let i = 0; i < rows.length; i += 500) {
    const chunk = rows.slice(i, i + 500).map((r) => ({ ...r, account_id: account, source: 'excel' }));
    const { error } = await client.from(table).insert(chunk);
    if (!error) {
      inserted += chunk.length;
      continue;
    }
    if (!isUniqueViolation(error)) throw new HttpError(500, error.message);
    for (const row of chunk) {
      const one = await client.from(table).insert(row);
      if (!one.error) inserted++;
      else if (isUniqueViolation(one.error)) conflicts++;
      else throw new HttpError(500, one.error.message);
    }
  }
  return { inserted, conflicts };
}

/**
 * Sube un Excel con cargos (formato "Total gastos": Fecha | Movimiento | Mas datos | Importe | Saldo).
 * Los cargos que ya existen (misma clave única, que depende del tipo de cuenta; ver dedupe.ts) en la base de
 * datos o se repiten dentro del fichero se omiten, así que subir el mismo fichero dos veces no duplica nada.
 * Con ?dry_run=1 solo devuelve lo que se importaría.
 */
transactionsRouter.post('/upload', upload.single('file'), async (req, res) => {
  if (!req.file) throw new HttpError(400, 'Adjunta un fichero Excel en el campo "file"');
  let parsed;
  try {
    parsed = await parseTransactionsWorkbook(req.file.buffer);
  } catch (e) {
    throw new HttpError(400, (e as Error).message);
  }
  const client = sb(req);
  const dryRun = req.query.dry_run === '1' || req.query.dry_run === 'true';

  let stored: Charge[] = [];
  if (parsed.rows.length) {
    const dates = parsed.rows.map((r) => r.date).sort();
    // Se compara con lo guardado tal cual: el Excel trae el mismo signo que la base de datos.
    stored = await loadTransactions(client, { from: dates[0], to: dates[dates.length - 1], accountId: accountId(req), kind: accountKind(req), raw: true });
  }
  const split = splitNewCharges(parsed.rows, stored, accountKind(req));

  let inserted = 0;
  let conflicts = 0;
  if (!dryRun) ({ inserted, conflicts } = await insertCharges(client, accountId(req), accountKind(req), split.toInsert));

  const existing = split.existing.length + conflicts;
  res.json({
    sheet: parsed.sheet,
    read: parsed.rows.length,
    inserted,
    to_insert: dryRun ? split.toInsert.length : inserted,
    existing,
    repeated_in_file: split.repeated.length,
    duplicates: existing + split.repeated.length,
    errors: parsed.errors.slice(0, 50),
    error_count: parsed.errors.length,
    dry_run: dryRun,
  });
});
