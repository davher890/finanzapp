-- FinanzApp: los cargos de tarjeta pasan a su propia tabla, con su propia clave única.
-- Ejecutar una vez en el SQL Editor de Supabase (después de 001–006).
--
--   finanzapp.transactions       cargos de cuentas.  Únicos por (usuario, cuenta, fecha, importe, saldo):
--                                el movimiento y "más datos" no cuentan, porque el mismo cargo puede traer
--                                textos distintos según el fichero.
--   finanzapp.card_transactions  cargos de tarjetas. Únicos por (usuario, tarjeta, fecha, movimiento,
--                                más datos, importe, saldo): los extractos de tarjeta no traen saldo, así que
--                                dos compras del mismo día y mismo importe en comercios distintos son cargos
--                                distintos y no se pierden.
--
-- 1. Crea card_transactions (mismas columnas; sus id empiezan en 1.000.000.000 para no coincidir con los
--    de transactions) y mueve allí los cargos de las tarjetas, conservando su id.
-- 2. En transactions (solo cuentas) fusiona en el más antiguo los cargos que coinciden en fecha, importe y
--    saldo, y BORRA los demás. El que se queda conserva su movimiento y, si no los tenía, toma el
--    "más datos" y la categoría manual de otro. Ningún cargo de tarjeta se borra.
-- 3. Cambia la clave única de transactions, las políticas RLS (cada tabla solo admite cuentas de su tipo)
--    y la vista months, que suma las dos tablas.
--
-- Para ver antes qué cargos de cuentas se borrarían (sin modificar nada), ejecuta solo esta consulta:
--
--   select id, account_id, date, movement, details, amount, balance, se_fusiona_en
--   from (
--     select t.*, min(t.id) over (
--       partition by t.user_id, t.account_id, t.date, t.amount, t.balance
--     ) as se_fusiona_en
--     from finanzapp.transactions t
--     join finanzapp.accounts a on a.id = t.account_id and a.kind = 'cuenta'
--   ) x
--   where id <> se_fusiona_en
--   order by date desc, movement;

begin;

-- 1. Tabla de cargos de tarjeta ----------------------------------------------------------------------

create table if not exists finanzapp.card_transactions (
  id                    bigint generated always as identity (start with 1000000000) primary key,
  user_id               uuid not null default auth.uid() references auth.users (id) on delete cascade,
  account_id            bigint not null references finanzapp.accounts (id) on delete cascade,
  date                  date not null,
  movement              text not null,
  details               text,
  amount                numeric(12, 2) not null,
  balance               numeric(12, 2),
  source                text not null default 'manual' check (source in ('manual', 'excel')),
  category_override_id  bigint references finanzapp.categories (id) on delete set null,
  created_at            timestamptz not null default now(),
  constraint card_transactions_unique_charge
    unique nulls not distinct (user_id, account_id, date, movement, details, amount, balance)
);
create index if not exists card_transactions_account_date_idx on finanzapp.card_transactions (account_id, date);

alter table finanzapp.card_transactions enable row level security;
grant select, insert, update, delete on finanzapp.card_transactions to authenticated;
grant all on finanzapp.card_transactions to service_role;
grant usage, select on all sequences in schema finanzapp to authenticated, service_role;

insert into finanzapp.card_transactions
  (id, user_id, account_id, date, movement, details, amount, balance, source, category_override_id, created_at)
overriding system value
select t.id, t.user_id, t.account_id, t.date, t.movement, t.details, t.amount, t.balance, t.source,
       t.category_override_id, t.created_at
from finanzapp.transactions t
join finanzapp.accounts a on a.id = t.account_id
where a.kind = 'tarjeta';

delete from finanzapp.transactions t
using finanzapp.accounts a
where a.id = t.account_id and a.kind = 'tarjeta';

-- 2. Cuentas: fusionar los cargos con la misma fecha, importe y saldo --------------------------------

-- Primero se quita la restricción antigua: al fusionar, el cargo que se queda puede tomar el "más datos"
-- de otro que aún existe.
alter table finanzapp.transactions drop constraint if exists transactions_unique_charge;

-- Cada cargo repetido → el cargo que se queda (el de menor id de su grupo; PARTITION BY agrupa los saldos vacíos).
create temporary table charge_merge on commit drop as
select t.id,
       min(t.id) over (partition by t.user_id, t.account_id, t.date, t.amount, t.balance) as keep_id,
       t.details,
       t.category_override_id
from finanzapp.transactions t;

delete from charge_merge where id = keep_id;

update finanzapp.transactions k
set details = coalesce(k.details, (
      select m.details from charge_merge m
      where m.keep_id = k.id and m.details is not null
      order by m.id limit 1)),
    category_override_id = coalesce(k.category_override_id, (
      select m.category_override_id from charge_merge m
      where m.keep_id = k.id and m.category_override_id is not null
      order by m.id limit 1))
where k.id in (select keep_id from charge_merge);

delete from finanzapp.transactions t
using charge_merge m
where t.id = m.id;

alter table finanzapp.transactions
  add constraint transactions_unique_charge
  unique nulls not distinct (user_id, account_id, date, amount, balance);

-- 3. Políticas: cada tabla solo admite cuentas de su tipo --------------------------------------------

drop policy if exists transactions_own on finanzapp.transactions;
create policy transactions_own on finanzapp.transactions
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from finanzapp.accounts a
      where a.id = account_id and a.user_id = (select auth.uid()) and a.kind = 'cuenta'
    )
    and (
      category_override_id is null
      or exists (
        select 1 from finanzapp.categories c
        where c.id = category_override_id and c.user_id = (select auth.uid())
      )
    )
  );

drop policy if exists card_transactions_own on finanzapp.card_transactions;
create policy card_transactions_own on finanzapp.card_transactions
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from finanzapp.accounts a
      where a.id = account_id and a.user_id = (select auth.uid()) and a.kind = 'tarjeta'
    )
    and (
      category_override_id is null
      or exists (
        select 1 from finanzapp.categories c
        where c.id = category_override_id and c.user_id = (select auth.uid())
      )
    )
  );

-- Vista de meses: las dos tablas; en las tarjetas el importe real es el guardado cambiado de signo (006).
drop view if exists finanzapp.months;
create view finanzapp.months with (security_invoker = true) as
select account_id,
       to_char(date, 'YYYY-MM') as month,
       count(*)::int            as transactions,
       sum(amount)              as net
from (
  select account_id, date, amount from finanzapp.transactions
  union all
  select account_id, date, -amount from finanzapp.card_transactions
) t
group by 1, 2;

grant select on finanzapp.months to authenticated;

commit;
