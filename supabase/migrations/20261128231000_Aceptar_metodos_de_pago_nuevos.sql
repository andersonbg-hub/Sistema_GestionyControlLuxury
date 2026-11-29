-- Los métodos creados desde Administración deben poder cobrarse. registrar_pago
-- recibe el enum metodo_pago, así que cada código guardado en metodos_pago se
-- agrega al enum. Los valores agregados permanecen aunque el método se elimine.
create or replace function public.aceptar_codigo_metodo_pago()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if to_regtype('public.metodo_pago') is not null then
    execute format(
      'alter type public.metodo_pago add value if not exists %L',
      new.codigo
    );
  end if;
  return null;
end;
$$;

revoke all on function public.aceptar_codigo_metodo_pago()
  from public, anon, authenticated;

-- Se ejecuta después de que las políticas de seguridad aceptan el cambio.
drop trigger if exists aceptar_codigo_metodo_pago on public.metodos_pago;
create trigger aceptar_codigo_metodo_pago
after insert or update of codigo on public.metodos_pago
for each row execute function public.aceptar_codigo_metodo_pago();

-- Incluye los métodos creados antes de este cambio.
update public.metodos_pago set codigo = codigo;
