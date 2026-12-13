import type { SupabaseClient } from '@supabase/supabase-js';
import { check, fetchAll } from './supabase.js';
import { categorize, type Category, type Transaction } from './categorize.js';

type Sb = SupabaseClient<any, any, any>;

/** Columnas de un cargo, con el tipo de su cuenta (para el signo del importe). */
export const TX_COLUMNS = 'id, date, movement, details, amount, balance, source, category_override_id, account:accounts(kind)';

export type AccountKind = 'cuenta' | 'tarjeta';

/**
 * Tabla de los cargos de una cuenta de ese tipo (sql/007): las tarjetas tienen la suya, con otra clave única.
 * Ambas tienen las mismas columnas.
 */
export const txTable = (kind: AccountKind) => (kind === 'tarjeta' ? 'card_transactions' : 'transactions');
const TX_TABLES = ['transactions', 'card_transactions'] as const;

/**
 * Signo con el que se guardan los importes respecto al signo real (− gasto, + ingreso).
 * Se guarda lo que trae el banco: en los extractos de tarjeta los cargos son positivos y las
 * devoluciones negativas, así que en una tarjeta el importe real es el guardado cambiado de signo.
 */
export const storedSign = (kind: AccountKind | null | undefined) => (kind === 'tarjeta' ? -1 : 1);

/** Pasa un importe con signo real (− gasto) al convenio con que se guarda en una cuenta de ese tipo, y viceversa. */
export const toStoredAmount = (amount: number, kind: AccountKind | null | undefined) => amount * storedSign(kind);
export const fromStoredAmount = toStoredAmount;

type TxRow = Omit<Transaction, 'amount' | 'balance'> & {
  amount: number | string;
  balance: number | string | null;
  // Relación muchos-a-uno: PostgREST devuelve un objeto (el tipo genérico de supabase-js dice array).
  account?: { kind: AccountKind } | { kind: AccountKind }[] | null;
};

/**
 * Fila de la base de datos → cargo. Con raw, el importe se deja como está guardado (para comparar
 * con los Excel al detectar duplicados); si no, con su signo real (− gasto, + ingreso).
 */
export function rowToTransaction(r: TxRow, { raw = false } = {}): Transaction {
  const { account, ...rest } = r;
  const kind = Array.isArray(account) ? account[0]?.kind : account?.kind;
  const amount = Number(r.amount);
  return {
    ...rest,
    amount: raw ? amount : fromStoredAmount(amount, kind),
    balance: r.balance == null ? null : Number(r.balance),
    category_override_id: r.category_override_id == null ? null : Number(r.category_override_id),
  };
}

export async function loadCategories(sb: Sb): Promise<Category[]> {
  const categories = check(
    await sb.from('categories').select('id, name, kind, position').order('position').order('id'),
    500,
  ) as Omit<Category, 'concepts'>[];
  const concepts = await fetchAll<{ id: number; category_id: number; pattern: string }>((from, to) =>
    sb.from('concepts').select('id, category_id, pattern').order('id').range(from, to),
  );
  const byCategory = new Map<number, { id: number; pattern: string }[]>();
  for (const c of concepts) {
    if (!byCategory.has(c.category_id)) byCategory.set(c.category_id, []);
    byCategory.get(c.category_id)!.push({ id: c.id, pattern: c.pattern });
  }
  return categories.map((c) => ({ ...c, concepts: byCategory.get(c.id) ?? [] }));
}

/** Filtro de cargos: rango de fechas y, si se indica, solo los de una cuenta o tarjeta. */
export interface TxFilter {
  from?: string;
  to?: string;
  accountId?: number;
  /** Tipo de la cuenta: solo se lee su tabla. Sin él, se leen las dos. */
  kind?: AccountKind;
  /** Importes tal como están guardados (sin pasar a signo real). */
  raw?: boolean;
}

export async function loadTransactions(sb: Sb, range: TxFilter = {}): Promise<Transaction[]> {
  const tables = range.kind ? [txTable(range.kind)] : TX_TABLES;
  const perTable = await Promise.all(
    tables.map((table) =>
      fetchAll<TxRow>((from, to) => {
        let q = sb.from(table).select(TX_COLUMNS);
        if (range.from) q = q.gte('date', range.from);
        if (range.to) q = q.lte('date', range.to);
        if (range.accountId != null) q = q.eq('account_id', range.accountId);
        return q.order('date').order('id').range(from, to);
      }),
    ),
  );
  const rows = perTable.flat().map((r) => rowToTransaction(r, { raw: range.raw }));
  if (perTable.length > 1) rows.sort((a, b) => a.date.localeCompare(b.date) || a.id - b.id);
  return rows;
}

export async function loadCategorized(sb: Sb, range: TxFilter = {}) {
  const [categories, transactions] = await Promise.all([loadCategories(sb), loadTransactions(sb, range)]);
  return { categories, transactions: categorize(transactions, categories) };
}
