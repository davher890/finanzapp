-- FinanzApp: categoría elegida a mano para un cargo concreto.
-- Ejecutar una vez en el SQL Editor de Supabase (después de 001–003).
--
-- Si category_override_id tiene valor, el cargo va a esa categoría sin mirar los conceptos;
-- si es NULL, se clasifica como siempre por sus conceptos. Al borrar la categoría el cargo
-- vuelve a clasificarse automáticamente.

begin;

alter table finanzapp.transactions
  add column if not exists category_override_id bigint
  references finanzapp.categories (id) on delete set null;

create index if not exists transactions_category_override_idx
  on finanzapp.transactions (category_override_id)
  where category_override_id is not null;

-- La categoría manual tiene que ser del propio usuario.
drop policy if exists transactions_own on finanzapp.transactions;
create policy transactions_own on finanzapp.transactions
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and (
      category_override_id is null
      or exists (
        select 1 from finanzapp.categories c
        where c.id = category_override_id and c.user_id = (select auth.uid())
      )
    )
  );

commit;
