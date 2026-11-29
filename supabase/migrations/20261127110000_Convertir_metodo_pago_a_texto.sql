-- Los métodos configurables no pueden almacenarse en el enum histórico.
-- La columna debe aceptar códigos creados desde Administración, como SIP.
do $$
declare
  constraint_row record;
begin
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'pagos'
      and column_name = 'metodo'
      and data_type <> 'text'
  ) then
    alter table public.pagos
      alter column metodo type text using metodo::text;
  end if;

  if to_regclass('public.pagos') is not null then
    for constraint_row in
      select con.conname
      from pg_constraint con
      where con.conrelid = 'public.pagos'::regclass
        and con.contype = 'c'
        and pg_get_constraintdef(con.oid) ilike '%metodo%'
    loop
      execute format(
        'alter table public.pagos drop constraint if exists %I',
        constraint_row.conname
      );
    end loop;
  end if;
end;
$$;
