-- FinanzApp: en las tarjetas, los importes se guardan como vienen del banco (cargos positivos,
-- devoluciones negativas) y la API les cambia el signo al leerlos (− gasto, + ingreso).
-- Esta vista hace lo mismo para el neto de cada mes.
-- Ejecutar una vez en el SQL Editor de Supabase (después de 005). No modifica ningún cargo.

begin;

drop view if exists finanzapp.months;
create view finanzapp.months with (security_invoker = true) as
select t.account_id,
       to_char(t.date, 'YYYY-MM') as month,
       count(*)::int              as transactions,
       sum(case when a.kind = 'tarjeta' then -t.amount else t.amount end) as net
from finanzapp.transactions t
join finanzapp.accounts a on a.id = t.account_id
group by 1, 2;

grant select on finanzapp.months to authenticated;

commit;
