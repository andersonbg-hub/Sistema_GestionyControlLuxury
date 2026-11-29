-- Plin pasa a tener su propio código para separarlo de Yape en caja y reportes.
-- Los pagos anteriores guardados como YAPE_PLIN no se pueden distinguir y
-- siguen mostrándose como Yape.
do $$
begin
  -- registrar_pago recibe el enum, así que debe aceptar el valor nuevo.
  if to_regtype('public.metodo_pago') is not null then
    execute 'alter type public.metodo_pago add value if not exists ''PLIN''';
  end if;
end;
$$;

update public.metodos_pago
set codigo = 'PLIN'
where lower(btrim(nombre)) = 'plin'
  and codigo in ('YAPE_PLIN', 'YAPE_PLIN_PLIN');
