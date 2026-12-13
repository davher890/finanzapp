-- FinanzApp: "más datos" y el movimiento dejan de formar parte de la clave única de un cargo.
-- Un cargo pasa a ser único por (usuario, cuenta, fecha, importe, saldo).
--
-- OJO con las cuentas o tarjetas cuyos extractos no traen saldo: dos cargos del mismo día y el mismo
-- importe en comercios distintos pasan a contar como el mismo cargo (se fusionan aquí y, al subir un
-- Excel, el segundo se omite).
-- Ejecutar una vez en el SQL Editor de Supabase (después de 001–006).
--
-- Si ya hay cargos que solo se diferencian en el movimiento o en "más datos", la restricción nueva no
-- se podría crear: se fusionan en el más antiguo (menor id), que conserva su movimiento y su "más datos"
-- (o, si no tenía, el del primero que lo tenga); lo mismo con la categoría elegida a mano.
-- Los demás se BORRAN.
--
-- Para ver antes qué cargos se borrarían (sin modificar nada), ejecuta solo esta consulta:
--
--   select id, account_id, date, movement, details, amount, balance, se_fusiona_en
--   from (
--     select t.*, min(t.id) over (
--       partition by t.user_id, t.account_id, t.date, t.amount, t.balance
--     ) as se_fusiona_en
--     from finanzapp.transactions t
--   ) x
--   where id <> se_fusiona_en
--   order by date desc, movement;

begin;

-- Primero se quita la restricción antigua: al fusionar, el cargo que se queda puede tomar el "más datos"
-- de otro que aún existe.
alter table finanzapp.transactions drop constraint if exists transactions_unique_charge;

-- Cada cargo repetido → el cargo que se queda (el de menor id de su grupo; PARTITION BY agrupa los saldos vacíos).
create temporary table charge_merge on commit drop as
select t.id,
       min(t.id) over (
         partition by t.user_id, t.account_id, t.date, t.amount, t.balance
       ) as keep_id,
       t.details,
       t.category_override_id
from finanzapp.transactions t;

delete from charge_merge where id = keep_id;

-- El que se queda hereda "más datos" y la categoría manual si no los tenía.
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

commit;
