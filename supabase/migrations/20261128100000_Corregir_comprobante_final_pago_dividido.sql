-- Al completar una cuenta dividida, registrar_pago emite el comprobante final.
-- El comprobante parcial existente usa el mismo pedido_id, por lo que debe
-- retirarse dentro de la misma transacción antes de emitir el comprobante final.
alter table public.notas_venta
  add column if not exists pago_id bigint references public.pagos(id);

alter table public.notas_venta
  drop constraint if exists notas_venta_pedido_id_key;

drop index if exists public.notas_venta_pedido_id_key;

create table if not exists public.nota_venta_detalle (
  nota_id bigint not null references public.notas_venta(id) on delete cascade,
  detalle_id bigint not null references public.detalle_pedido(id),
  cantidad integer not null check (cantidad > 0),
  primary key (nota_id, detalle_id)
);

create index if not exists nota_venta_detalle_nota_idx
  on public.nota_venta_detalle (nota_id);

grant select on public.nota_venta_detalle to authenticated;

ALTER TABLE public.nota_venta_detalle ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS auth_read_write ON public.nota_venta_detalle;
CREATE POLICY auth_read_write ON public.nota_venta_detalle
    FOR ALL
    TO authenticated
    USING (true)
    WITH CHECK (true);


-- Policy allowing authenticated users to read and write rows (adjust condition as needed)
CREATE POLICY auth_read_write ON public.nota_venta_detalle
    FOR ALL
    TO authenticated
    USING (true)
    WITH CHECK (true);

-- Policy allowing authenticated users to read and write rows (adjust condition as needed)
create policy "auth_read_write" on public.nota_venta_detalle
    for all
    to authenticated
    using (true)
    with check (true);
-- Policy allowing authenticated users to read and write rows (adjust condition as needed)
create policy "auth_read_write" on public.nota_venta_detalle
    for all
    to authenticated
    using (true)
    with check (true);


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
  v_cuenta_completa boolean;
  v_notas_antes integer;
  v_nota_id bigint;
  v_pago_id bigint;
begin
  if coalesce(jsonb_typeof(p_items), '') <> 'array'
      or jsonb_array_length(p_items) = 0 then
    raise exception 'La cuenta parcial debe incluir productos.' using errcode = 'PT400';
  end if;

  if p_monto is null or p_monto <= 0 then
    raise exception 'La cuenta parcial debe tener un importe mayor a cero.' using errcode = 'PT400';
  end if;

  perform 1 from public.pedidos where id = p_pedido_id for update;
  if not found then
    raise exception 'El pedido no existe.' using errcode = 'PT404';
  end if;

  for v_item in
    select * from jsonb_to_recordset(p_items)
      as items(detalle_id bigint, cantidad integer)
  loop
    if v_item.detalle_id is null
        or v_item.cantidad is null
        or v_item.cantidad < 1 then
      raise exception 'Cada producto debe tener una cantidad válida.' using errcode = 'PT400';
    end if;

    select d.id, d.pedido_id, d.cantidad, d.cantidad_pagada, d.precio_unitario
      into v_linea
      from public.detalle_pedido d
      where d.id = v_item.detalle_id
        and d.pedido_id = p_pedido_id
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
  ) into v_pendiente;

  if v_total > v_pendiente + 0.001 or abs(v_total - p_monto) > 0.001 then
    raise exception 'El importe no coincide con los productos pendientes.' using errcode = 'PT409';
  end if;

  for v_item in
    select * from jsonb_to_recordset(p_items)
      as items(detalle_id bigint, cantidad integer)
  loop
    update public.detalle_pedido
       set cantidad_pagada = cantidad_pagada + v_item.cantidad
     where id = v_item.detalle_id;
  end loop;

  select count(*)::integer into v_notas_antes
    from public.notas_venta
   where pedido_id = p_pedido_id;

  select not exists (
    select 1
      from public.detalle_pedido d
     where d.pedido_id = p_pedido_id
       and d.cantidad_pagada < d.cantidad
  ) into v_cuenta_completa;

  perform public.registrar_pago(
    p_pedido_id,
    p_metodo::public.metodo_pago,
    p_monto,
    p_referencia,
    p_efectivo_recibido,
    p_cobro_anticipado_confirmado
  );

  select id into v_pago_id
    from public.pagos
   where pedido_id = p_pedido_id
   order by creado_en desc, id desc
   limit 1;

  if (select count(*) from public.notas_venta where pedido_id = p_pedido_id)
      > v_notas_antes then
    select id into v_nota_id
      from public.notas_venta
     where pedido_id = p_pedido_id
     order by id desc
     limit 1;
    update public.notas_venta
       set total = p_monto, pago_id = v_pago_id
     where id = v_nota_id;
  else
    insert into public.notas_venta (pedido_id, total)
    values (p_pedido_id, p_monto)
    returning id into v_nota_id;
    update public.notas_venta
       set pago_id = v_pago_id
     where id = v_nota_id;
  end if;

  for v_item in
    select * from jsonb_to_recordset(p_items)
      as items(detalle_id bigint, cantidad integer)
  loop
    insert into public.nota_venta_detalle (nota_id, detalle_id, cantidad)
    values (v_nota_id, v_item.detalle_id, v_item.cantidad);
  end loop;

  return p_pedido_id;
end;
$$;

revoke all on function public.registrar_pago_dividido(
  bigint, jsonb, text, numeric, text, numeric, boolean
) from public, anon;
grant execute on function public.registrar_pago_dividido(
  bigint, jsonb, text, numeric, text, numeric, boolean
) to authenticated;
