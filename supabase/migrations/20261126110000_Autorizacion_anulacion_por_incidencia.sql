begin;

alter table public.pedidos
  add column if not exists autorizacion_anulacion_incidencia boolean not null default false,
  add column if not exists autorizacion_anulacion_por uuid references public.usuarios(id),
  add column if not exists autorizacion_anulacion_en timestamptz;

create or replace function public.autorizar_anulacion_incidencia(
  p_pedido_id bigint
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_rol text;
  v_estado public.estado_pedido;
  v_incidente text;
  v_tiene_pagos boolean;
begin
  select u.rol::text into v_rol
  from public.usuarios u
  where u.id = v_actor and u.activo;
  if v_rol is null or v_rol not in ('ADMINISTRADOR', 'GERENTE') then
    raise sqlstate 'PT403' using message = 'Solo Administración puede autorizar esta anulación.';
  end if;

  select p.estado, p.incidencia_cocina,
    exists (select 1 from public.pagos a where a.pedido_id = p.id)
  into v_estado, v_incidente, v_tiene_pagos
  from public.pedidos p
  where p.id = p_pedido_id
  for update;
  if not found then
    raise sqlstate 'PT404' using message = 'No se encontró el pedido.';
  end if;
  if nullif(btrim(v_incidente), '') is null or v_tiene_pagos
      or v_estado in ('PAGADO', 'CANCELADO', 'POR_COBRAR') then
    raise sqlstate 'PT409' using message = 'El pedido no puede autorizarse para anulación.';
  end if;

  update public.pedidos
  set autorizacion_anulacion_incidencia = true,
      autorizacion_anulacion_por = v_actor,
      autorizacion_anulacion_en = pg_catalog.now(),
      actualizado_en = pg_catalog.now()
  where id = p_pedido_id;

  insert into public.auditoria_movimientos
    (actor_id, actor_rol, accion, entidad, entidad_id)
  values
    (v_actor, v_rol, 'Autorizar anulación por incidencia', 'pedidos', p_pedido_id::text);
end;
$$;

create or replace function public.anular_pedido_por_incidencia(
  p_pedido_id bigint
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_rol text;
  v_estado public.estado_pedido;
  v_autorizada boolean;
  v_incidente text;
  v_tiene_pagos boolean;
begin
  select u.rol::text into v_rol
  from public.usuarios u
  where u.id = v_actor and u.activo;
  if v_rol is null or v_rol not in ('CAJERO', 'ADMINISTRADOR') then
    raise sqlstate 'PT403' using message = 'Solo Caja puede ejecutar esta anulación.';
  end if;

  select p.estado, p.autorizacion_anulacion_incidencia, p.incidencia_cocina,
    exists (select 1 from public.pagos a where a.pedido_id = p.id)
  into v_estado, v_autorizada, v_incidente, v_tiene_pagos
  from public.pedidos p
  where p.id = p_pedido_id
  for update;
  if not found then
    raise sqlstate 'PT404' using message = 'No se encontró el pedido.';
  end if;
  if not v_autorizada or nullif(btrim(v_incidente), '') is null
      or v_tiene_pagos or v_estado in ('PAGADO', 'CANCELADO') then
    raise sqlstate 'PT409' using message = 'El pedido no tiene una autorización vigente.';
  end if;

  update public.pedidos
  set estado = 'CANCELADO', actualizado_en = pg_catalog.now()
  where id = p_pedido_id;

  insert into public.auditoria_movimientos
    (actor_id, actor_rol, accion, entidad, entidad_id)
  values
    (v_actor, v_rol, 'Anular pedido por incidencia autorizada', 'pedidos', p_pedido_id::text);
end;
$$;

revoke all on function public.autorizar_anulacion_incidencia(bigint)
  from public, anon, authenticated;
grant execute on function public.autorizar_anulacion_incidencia(bigint)
  to authenticated;
revoke all on function public.anular_pedido_por_incidencia(bigint)
  from public, anon, authenticated;
grant execute on function public.anular_pedido_por_incidencia(bigint)
  to authenticated;

commit;
