-- Administración y Gerencia avisan a Cocina de los pedidos en espera. El aviso
-- viaja en el propio pedido y llega en vivo con los demás cambios de pedidos.
alter table public.pedidos
  add column if not exists aviso_cocina_en timestamptz,
  add column if not exists aviso_cocina_visto_en timestamptz;

create or replace function public.avisar_cocina_pedidos(p_pedido_ids bigint[])
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_enviados integer;
begin
  if not exists (
    select 1 from public.usuarios
    where id = auth.uid() and activo
      and rol::text in ('ADMINISTRADOR', 'GERENTE')
  ) then
    raise exception 'Solo Administración o Gerencia pueden avisar a Cocina.'
      using errcode = 'PT403';
  end if;

  -- Un pedido admite otro aviso cinco minutos después del anterior.
  update public.pedidos p
     set aviso_cocina_en = now(),
         aviso_cocina_visto_en = null
   where p.id = any (p_pedido_ids)
     and p.estado::text <> 'CANCELADO'
     and (p.aviso_cocina_en is null
          or p.aviso_cocina_en <= now() - interval '5 minutes')
     and exists (
       select 1 from public.detalle_pedido d
       where d.pedido_id = p.id
         and not d.atiende_mesero
         and d.estado::text in ('PENDIENTE', 'EN_PREPARACION')
     );
  get diagnostics v_enviados = row_count;

  if v_enviados = 0 then
    raise exception 'No hay pedidos para avisar: ya están listos o se avisaron hace menos de cinco minutos.'
      using errcode = 'PT409';
  end if;
end;
$$;

create or replace function public.confirmar_aviso_cocina(p_pedido_id bigint)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not exists (
    select 1 from public.usuarios
    where id = auth.uid() and activo
      and rol::text in ('COCINERO', 'JEFE_COCINA')
  ) then
    raise exception 'Solo Cocina puede confirmar el aviso.'
      using errcode = 'PT403';
  end if;

  update public.pedidos
     set aviso_cocina_visto_en = now()
   where id = p_pedido_id
     and aviso_cocina_en is not null
     and aviso_cocina_visto_en is null;
end;
$$;

revoke all on function public.avisar_cocina_pedidos(bigint[]) from public, anon;
grant execute on function public.avisar_cocina_pedidos(bigint[]) to authenticated;
revoke all on function public.confirmar_aviso_cocina(bigint) from public, anon;
grant execute on function public.confirmar_aviso_cocina(bigint) to authenticated;

-- PostgREST debe ver las funciones y columnas nuevas.
notify pgrst, 'reload schema';
