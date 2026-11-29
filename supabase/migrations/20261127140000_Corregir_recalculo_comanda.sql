-- Reemplaza una versión antigua de esta función que referenciaba el tipo
-- eliminado estado_mesa. El estado de la comanda usa estado_pedido.
create or replace function public.recalcular_estado_preparacion_comanda(
  p_pedido_id bigint
)
returns void
language sql
security invoker
set search_path = ''
as $$
  with lineas as (
    select
      count(*) as total,
      bool_or(not atiende_mesero and estado = 'EN_PREPARACION') as preparando,
      bool_or(not atiende_mesero and estado = 'PENDIENTE') as pendiente_cocina,
      bool_or(not atiende_mesero) as tiene_cocina,
      bool_or(estado <> 'ENTREGADO') as pendiente_entrega
    from public.detalle_pedido
    where pedido_id = p_pedido_id
  ), preparacion as (
    select case
      when preparando then 'EN_PREPARACION'::public.estado_pedido
      when pendiente_cocina or (not tiene_cocina and pendiente_entrega)
        then 'PENDIENTE'::public.estado_pedido
      else 'LISTO'::public.estado_pedido
    end as estado
    from lineas
    where total > 0
  )
  update public.pedidos p
  set estado = preparacion.estado, actualizado_en = pg_catalog.now()
  from preparacion
  where p.id = p_pedido_id
    and p.retirada_en is null
    and p.estado in ('PENDIENTE', 'EN_PREPARACION', 'LISTO')
    and p.estado is distinct from preparacion.estado;
$$;

revoke all on function public.recalcular_estado_preparacion_comanda(bigint)
  from public, anon, authenticated;
