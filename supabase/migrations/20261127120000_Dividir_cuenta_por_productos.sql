alter table public.detalle_pedido
  add column if not exists cantidad_pagada integer not null default 0;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'detalle_pedido_cantidad_pagada_valida'
      and conrelid = 'public.detalle_pedido'::regclass
  ) then
    alter table public.detalle_pedido
      add constraint detalle_pedido_cantidad_pagada_valida
      check (cantidad_pagada between 0 and cantidad);
  end if;
end;
$$;

create or replace function public.registrar_pago_dividido(
  p_pedido_id bigint,
  p_items jsonb,
  p_metodo text,
  p_monto numeric,
  p_referencia text default null,
  p_efectivo_recibido numeric default null,
  p_cobro_anticipado_confirmado boolean default false
)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_item record;
  v_linea record;
  v_total numeric := 0;
  v_pendiente numeric;
begin
  if coalesce(jsonb_typeof(p_items), '') <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'La cuenta parcial debe incluir productos.' using errcode = 'PT400';
  end if;

  if p_monto is null or p_monto <= 0 then
    raise exception 'La cuenta parcial debe tener un importe mayor a cero.' using errcode = 'PT400';
  end if;

  -- Lockea el pedido y sus líneas para impedir que dos cajas cobren la misma unidad.
  perform 1 from public.pedidos where id = p_pedido_id for update;
  if not found then
    raise exception 'El pedido no existe.' using errcode = 'PT404';
  end if;

  for v_item in
    select * from jsonb_to_recordset(p_items)
      as items(detalle_id bigint, cantidad integer)
  loop
    if v_item.detalle_id is null or v_item.cantidad is null or v_item.cantidad < 1 then
      raise exception 'Cada producto debe tener una cantidad válida.' using errcode = 'PT400';
    end if;

    select d.id, d.pedido_id, d.cantidad, d.cantidad_pagada, d.precio_unitario
      into v_linea
      from public.detalle_pedido d
      where d.id = v_item.detalle_id and d.pedido_id = p_pedido_id
      for update;
    if not found then
      raise exception 'El producto no pertenece a este pedido.' using errcode = 'PT409';
    end if;
    if v_item.cantidad > v_linea.cantidad - v_linea.cantidad_pagada then
      raise exception 'La cantidad seleccionada supera la pendiente.' using errcode = 'PT409';
    end if;
    v_total := v_total + v_item.cantidad * v_linea.precio_unitario;
  end loop;

  select greatest(
    0,
    (select coalesce(sum(d.cantidad * d.precio_unitario), 0)
       from public.detalle_pedido d
      where d.pedido_id = p_pedido_id)
    - (select coalesce(sum(pg.monto), 0)
         from public.pagos pg
        where pg.pedido_id = p_pedido_id)
  )
    into v_pendiente
    ;
  if v_total > v_pendiente + 0.001 or abs(v_total - p_monto) > 0.001 then
    raise exception 'El importe no coincide con los productos pendientes.' using errcode = 'PT409';
  end if;

  -- Se reutiliza el cobro y la emisión de comprobante existentes.
  -- Todo este procedimiento es una sola transacción: si falla el cobro,
  -- las cantidades reservadas se revierten junto con él.
  for v_item in
    select * from jsonb_to_recordset(p_items)
      as items(detalle_id bigint, cantidad integer)
  loop
    update public.detalle_pedido
      set cantidad_pagada = cantidad_pagada + v_item.cantidad
      where id = v_item.detalle_id;
  end loop;

  perform public.registrar_pago(
    p_pedido_id,
    p_metodo,
    p_monto,
    p_referencia,
    p_efectivo_recibido,
    p_cobro_anticipado_confirmado
  );

  -- Un abono parcial también es un comprobante independiente. El cobro
  -- completo conserva la emisión normal del procedimiento existente.
  if exists (
    select 1
    from public.detalle_pedido d
    where d.pedido_id = p_pedido_id
      and d.cantidad_pagada < d.cantidad
  ) then
    insert into public.notas_venta (pedido_id, total)
    values (p_pedido_id, p_monto);
  end if;

  return p_pedido_id;
end;
$$;

revoke all on function public.registrar_pago_dividido(
  bigint, jsonb, text, numeric, text, numeric, boolean
) from public, anon;
grant execute on function public.registrar_pago_dividido(
  bigint, jsonb, text, numeric, text, numeric, boolean
) to authenticated;
