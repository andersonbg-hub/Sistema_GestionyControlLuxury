-- Yape y Plin comparten el valor YAPE_PLIN del enum de pagos.
alter table public.metodos_pago
  drop constraint if exists metodos_pago_codigo_unico;

update public.metodos_pago
set codigo = 'YAPE_PLIN'
where nombre = 'Plin'
  and codigo = 'YAPE_PLIN_PLIN';
