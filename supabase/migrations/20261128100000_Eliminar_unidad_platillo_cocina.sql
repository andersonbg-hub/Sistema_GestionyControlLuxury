
begin;

create or replace function public.descartar_detalle_pedido(
  p_detalle_id bigint
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_rol text;
  v_pedido_id bigint;
  v_pedido_estado public.estado_pedido;
  v_retirada_en boolean;
  v_detalle_estado public.estado_item;
  v_atiende_mesero boolean;
  v_tiene_pagos boolean;
  v_cantidad integer;
begin
  select u.rol::text
  into v_rol
  from public.usuarios u
  where u.id = v_actor and u.activo;

  if v_rol is null
     or v_rol not in ('ADMINISTRADOR', 'COCINERO', 'JEFE_COCINA') then
    raise sqlstate 'PT403'
      using message = 'No tienes permiso para descartar platillos de cocina.';
  end if;

  select p.id, p.estado, p.retirada_en is not null
  into v_pedido_id, v_pedido_estado, v_retirada_en
  from public.pedidos p
  join public.detalle_pedido d on d.pedido_id = p.id
  where d.id = p_detalle_id
  for update of p;

  if not found then
    raise sqlstate 'PT404'
      using message = 'No se encontró el platillo en la comanda.';
  end if;

  select d.estado, d.atiende_mesero, d.cantidad
  into v_detalle_estado, v_atiende_mesero, v_cantidad
  from public.detalle_pedido d
  where d.id = p_detalle_id
    and d.pedido_id = v_pedido_id
  for update;

  select exists (
    select 1
    from public.pagos a
    where a.pedido_id = v_pedido_id
  )
  into v_tiene_pagos;

  if v_retirada_en
     or v_pedido_estado = 'CANCELADO'
     or v_tiene_pagos
     or v_pedido_estado = 'POR_COBRAR'
     or v_pedido_estado = 'PAGADO' then
    raise sqlstate 'PT409'
      using message = 'La comanda ya está en cobro, pagada o cerrada.';
  end if;

  if v_atiende_mesero then
    raise sqlstate 'PT403'
      using message = 'Este producto se confirma desde la entrega de bebidas y postres.';
  end if;

  if v_detalle_estado <> 'PENDIENTE' then
    raise sqlstate 'PT409'
      using message = 'El platillo ya inició su preparación.';
  end if;

  if v_cantidad > 1 then
    update public.detalle_pedido
    set cantidad = cantidad - 1
    where id = p_detalle_id;
  else
    delete from public.detalle_pedido
    where id = p_detalle_id;
  end if;

  if not exists (
    select 1
    from public.detalle_pedido
    where pedido_id = v_pedido_id
  ) then
    update public.pedidos
    set estado = 'CANCELADO',
        actualizado_en = pg_catalog.now()
    where id = v_pedido_id;
  else
    perform public.recalcular_estado_preparacion_comanda(v_pedido_id);
  end if;

  insert into public.auditoria_movimientos (
    actor_id,
    actor_rol,
    accion,
    entidad,
    entidad_id
  )
  values (
    v_actor,
    v_rol,
    'Eliminar una unidad de platillo pendiente en cocina',
    'detalle_pedido',
    p_detalle_id::text
  );
end;
$$;

revoke all on function public.descartar_detalle_pedido(bigint)
from public, anon, authenticated;

grant execute on function public.descartar_detalle_pedido(bigint)
to authenticated;

commit;
