import type { CategorizedTransaction } from './categorize.js';

export interface DuplicateGroup {
  /** Importe común (con su signo: − gasto, + ingreso). */
  amount: number;
  count: number;
  /** Fechas del cargo más antiguo y el más reciente del grupo. */
  from: string;
  to: string;
  /** Del más reciente al más antiguo. */
  transactions: CategorizedTransaction[];
}

const DAY_MS = 24 * 60 * 60 * 1000;
const dayDiff = (a: string, b: string) => Math.round((Date.parse(b) - Date.parse(a)) / DAY_MS);
const cents = (n: number) => Math.round(n * 100);

export interface DuplicateOptions {
  /**
   * Exigir también el mismo saldo (en cuentas: dos cargos con saldo distinto no son el mismo cargo).
   * Un saldo vacío solo coincide con otro vacío. En tarjetas no se usa: sus extractos no traen saldo.
   */
  sameBalance?: boolean;
}

/**
 * Cargos sospechosos de estar duplicados: mismo importe exacto y mismo signo (y mismo saldo, con sameBalance).
 * Con maxDays, dentro de cada importe solo se agrupan los cargos que están a como mucho maxDays días
 * del anterior (0 = el mismo día), para no marcar como duplicados los pagos que se repiten cada mes
 * (suscripciones, recibos). Sin maxDays, todos los cargos con ese importe forman un grupo.
 * Grupos del más reciente al más antiguo.
 */
export function findDuplicates(
  transactions: CategorizedTransaction[],
  maxDays?: number | null,
  { sameBalance = false }: DuplicateOptions = {},
): DuplicateGroup[] {
  const byAmount = new Map<string, CategorizedTransaction[]>();
  for (const t of transactions) {
    if (cents(t.amount) === 0) continue;
    const key = sameBalance
      ? `${cents(t.amount)}|${t.balance == null ? '-' : cents(t.balance)}`
      : String(cents(t.amount));
    if (!byAmount.has(key)) byAmount.set(key, []);
    byAmount.get(key)!.push(t);
  }

  const groups: DuplicateGroup[] = [];
  for (const list of byAmount.values()) {
    if (list.length < 2) continue;
    list.sort((a, b) => a.date.localeCompare(b.date) || a.id - b.id);
    let current: CategorizedTransaction[] = [list[0]];
    const flush = () => {
      if (current.length < 2) return;
      groups.push({
        amount: current[0].amount,
        count: current.length,
        from: current[0].date,
        to: current[current.length - 1].date,
        transactions: [...current].reverse(),
      });
    };
    for (const t of list.slice(1)) {
      const prev = current[current.length - 1];
      if (maxDays == null || dayDiff(prev.date, t.date) <= maxDays) current.push(t);
      else {
        flush();
        current = [t];
      }
    }
    flush();
  }
  return groups.sort((a, b) => b.to.localeCompare(a.to) || a.amount - b.amount);
}
