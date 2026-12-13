-- FinanzApp: cuentas y tarjetas. Cada cargo pertenece a una cuenta o tarjeta del usuario.
-- Ejecutar una vez en el SQL Editor de Supabase (después de 001–004).
--
-- 1. Crea la tabla accounts (solo nombre y tipo: no se guarda ningún número de cuenta ni de tarjeta).
-- 2. Añade transactions.account_id. Los cargos que ya existen pasan a una cuenta "Cuenta principal"
--    que se crea para cada usuario que tenga cargos.
-- 3. La unicidad de un cargo pasa a ser por cuenta: el mismo cargo puede estar en dos cuentas.
-- 4. La vista months se agrupa también por cuenta.
-- Al borrar una cuenta se borran sus cargos.

begin;

create table if not exists finanzapp.accounts (
  id          bigint generated always as identity primary key,
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name        text not null check (length(trim(name)) > 0),
  kind        text not null default 'cuenta' check (kind in ('cuenta', 'tarjeta')),
  created_at  timestamptz not null default now(),
  unique (user_id, name)
);

alter table finanzapp.accounts enable row level security;

drop policy if exists accounts_own on finanzapp.accounts;
create policy accounts_own on finanzapp.accounts
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

grant select, insert, update, delete on finanzapp.accounts to authenticated;
grant all on finanzapp.accounts to service_role;
grant usage, select on all sequences in schema finanzapp to authenticated, service_role;

alter table finanzapp.transactions
  add column if not exists account_id bigint references finanzapp.accounts (id) on delete cascade;

insert into finanzapp.accounts (user_id, name, kind)
select distinct t.user_id, 'Cuenta principal', 'cuenta'
from finanzapp.transactions t
where t.account_id is null
on conflict (user_id, name) do nothing;

update finanzapp.transactions t
set account_id = a.id
from finanzapp.accounts a
where t.account_id is null
  and a.user_id = t.user_id
  and a.name = 'Cuenta principal';

alter table finanzapp.transactions alter column account_id set not null;

create index if not exists transactions_account_date_idx on finanzapp.transactions (account_id, date);

alter table finanzapp.transactions drop constraint if exists transactions_unique_charge;
alter table finanzapp.transactions
  add constraint transactions_unique_charge
  unique nulls not distinct (user_id, account_id, date, movement, details, amount, balance);

-- La cuenta y la categoría manual (004) tienen que ser del propio usuario.
drop policy if exists transactions_own on finanzapp.transactions;
create policy transactions_own on finanzapp.transactions
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from finanzapp.accounts a
      where a.id = account_id and a.user_id = (select auth.uid())
    )
    and (
      category_override_id is null
      or exists (
        select 1 from finanzapp.categories c
        where c.id = category_override_id and c.user_id = (select auth.uid())
      )
    )
  );

drop view if exists finanzapp.months;
create view finanzapp.months with (security_invoker = true) as
select account_id,
       to_char(date, 'YYYY-MM') as month,
       count(*)::int            as transactions,
       sum(amount)              as net
from finanzapp.transactions
group by 1, 2;

grant select on finanzapp.months to authenticated;

commit;
