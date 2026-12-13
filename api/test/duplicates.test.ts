import { test } from 'node:test';
import assert from 'node:assert/strict';
import { findDuplicates } from '../src/lib/duplicates.js';
import type { CategorizedTransaction } from '../src/lib/categorize.js';

let nextId = 1;
const tx = (date: string, amount: number, movement = 'X'): CategorizedTransaction => ({
  id: nextId++,
  date,
  movement,
  details: null,
  amount,
  balance: null,
  category_id: null,
  category: null,
});

test('agrupa importes iguales con el mismo signo y no mezcla signos', () => {
  const groups = findDuplicates([
    tx('2025-01-01', -45.3),
    tx('2025-01-02', -45.3),
    tx('2025-01-02', 45.3),
    tx('2025-01-05', -12),
  ]);
  assert.equal(groups.length, 1);
  assert.equal(groups[0].amount, -45.3);
  assert.equal(groups[0].count, 2);
  assert.deepEqual([groups[0].from, groups[0].to], ['2025-01-01', '2025-01-02']);
  // Del más reciente al más antiguo.
  assert.equal(groups[0].transactions[0].date, '2025-01-02');
});

test('compara céntimos, no decimales en coma flotante', () => {
  const groups = findDuplicates([tx('2025-01-01', -0.1 - 0.2), tx('2025-01-01', -0.3)]);
  assert.equal(groups.length, 1);
});

test('con ventana de días separa los pagos de cada mes', () => {
  const monthly = [tx('2025-01-10', -9.99), tx('2025-02-10', -9.99), tx('2025-02-11', -9.99), tx('2025-03-10', -9.99)];
  assert.equal(findDuplicates(monthly).length, 1); // sin ventana: un grupo con los 4
  assert.equal(findDuplicates(monthly)[0].count, 4);
  const within3 = findDuplicates(monthly, 3);
  assert.equal(within3.length, 1);
  assert.deepEqual(within3[0].transactions.map((t) => t.date), ['2025-02-11', '2025-02-10']);
  assert.equal(findDuplicates(monthly, 0).length, 0); // el mismo día: ninguno
});

test('grupos del más reciente al más antiguo', () => {
  const groups = findDuplicates([
    tx('2025-01-01', -5),
    tx('2025-01-01', -5),
    tx('2025-03-01', -7),
    tx('2025-03-01', -7),
  ]);
  assert.deepEqual(groups.map((g) => g.amount), [-7, -5]);
});

test('en cuentas, con saldo distinto no son duplicados', () => {
  const rows = [
    { ...tx('2025-04-01', -20), balance: 500 },
    { ...tx('2025-04-02', -20), balance: 480 }, // saldo distinto: otro cargo
    { ...tx('2025-04-02', -20), balance: 500 }, // mismo importe y saldo: sospechoso con el primero
    { ...tx('2025-04-03', -20), balance: null },
  ];
  // Sin exigir saldo (tarjetas): los cuatro.
  assert.equal(findDuplicates(rows, 3)[0].count, 4);
  // Exigiendo saldo (cuentas): solo los dos con saldo 500; el vacío solo coincide con otro vacío.
  const groups = findDuplicates(rows, 3, { sameBalance: true });
  assert.equal(groups.length, 1);
  assert.deepEqual(groups[0].transactions.map((t) => t.balance), [500, 500]);
});
