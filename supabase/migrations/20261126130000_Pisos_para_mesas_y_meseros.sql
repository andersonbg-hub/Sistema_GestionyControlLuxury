alter table public.mesas
  add column if not exists piso integer not null default 1;

update public.mesas
set piso = 1
where piso is null or piso < 1;

alter table public.mesas
  drop constraint if exists mesas_piso_check;
alter table public.mesas
  add constraint mesas_piso_check check (piso between 1 and 99);

update public.usuarios
set departamento = case
  when lower(btrim(departamento)) in ('primer piso', 'piso 1') then 'Piso 1'
  when lower(btrim(departamento)) in ('segundo piso', 'piso 2') then 'Piso 2'
  when rol = 'MESERO' and nullif(btrim(departamento), '') is null then 'Piso 1'
  else departamento
end
where rol = 'MESERO';

alter table public.usuarios
  drop constraint if exists usuarios_mesero_piso_check;
alter table public.usuarios
  add constraint usuarios_mesero_piso_check
  check (
    rol <> 'MESERO'
    or departamento ~* '^piso[[:space:]]+[1-9][0-9]*$'
  );

create or replace function public.validar_piso_pedido_mesero()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_rol text;
  v_piso integer;
  v_mesa_piso integer;
begin
  if new.mesa_id is null or new.mesero_id is null then
    return new;
  end if;

  select rol, nullif(substring(departamento from '[0-9]+'), '')::integer
    into v_rol, v_piso
  from public.usuarios
  where id = new.mesero_id and activo;

  if v_rol = 'MESERO' then
    select piso into v_mesa_piso from public.mesas where id = new.mesa_id;
    if v_piso is null or v_mesa_piso is distinct from v_piso then
      raise exception 'El mesero solo puede registrar pedidos en su piso asignado.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists validar_piso_pedido_mesero on public.pedidos;
create trigger validar_piso_pedido_mesero
before insert or update of mesa_id, mesero_id on public.pedidos
for each row execute function public.validar_piso_pedido_mesero();

revoke all on function public.validar_piso_pedido_mesero() from public, anon, authenticated;
