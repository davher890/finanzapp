import type { AccountKind } from './data.js';

/**
 * Cuándo dos cargos son el mismo (sql/007), dentro de una misma cuenta o tarjeta:
 * - Cuenta:  misma fecha, importe y saldo. El movimiento y "más datos" no cuentan: el mismo cargo puede
 *            traer textos distintos según el fichero del que venga (restricción transactions_unique_charge).
 * - Tarjeta: misma fecha, movimiento, "más datos", importe y saldo. Los extractos de tarjeta no traen saldo,
 *            así que dos compras del mismo día y mismo importe en comercios distintos son cargos distintos
 *            (restricción card_transactions_unique_charge).
 * Aquí se calcula lo mismo que la base de datos para avisar antes de insertar.
 */
export interface ChargeKeyFields {
  date: string;
  movement: string;
  details: string | null;
  amount: number;
  balance: number | null;
}

const money = (n: number) => (Math.round(n * 100) / 100).toFixed(2);

/** Normaliza los campos como se guardan: textos sin espacios a los lados, "" → null, importes a 2 decimales. */
export function normalizeCharge<T extends ChargeKeyFields>(t: T): T {
  const details = t.details == null ? null : t.details.trim() || null;
  return {
    ...t,
    movement: t.movement.trim(),
    details,
    amount: Math.round(t.amount * 100) / 100,
    balance: t.balance == null ? null : Math.round(t.balance * 100) / 100,
  };
}

export function chargeKey(t: ChargeKeyFields, kind: AccountKind = 'cuenta'): string {
  const n = normalizeCharge(t);
  const balance = n.balance == null ? null : money(n.balance);
  return kind === 'tarjeta'
    ? JSON.stringify([n.date, n.movement, n.details, money(n.amount), balance])
    : JSON.stringify([n.date, money(n.amount), balance]);
}

export interface DedupeResult<T> {
  /** Cargos nuevos, ya normalizados. */
  toInsert: T[];
  /** Filas que ya estaban en la base de datos. */
  existing: T[];
  /** Filas repetidas dentro del propio fichero (solo se importa la primera). */
  repeated: T[];
}

export function splitNewCharges<T extends ChargeKeyFields>(
  rows: T[],
  stored: ChargeKeyFields[],
  kind: AccountKind = 'cuenta',
): DedupeResult<T> {
  const inDb = new Set(stored.map((t) => chargeKey(t, kind)));
  const seen = new Set<string>();
  const out: DedupeResult<T> = { toInsert: [], existing: [], repeated: [] };
  for (const row of rows) {
    const normalized = normalizeCharge(row);
    const key = chargeKey(normalized, kind);
    if (inDb.has(key)) out.existing.push(normalized);
    else if (seen.has(key)) out.repeated.push(normalized);
    else {
      seen.add(key);
      out.toInsert.push(normalized);
    }
  }
  return out;
}
