-- Los comprobantes de cuentas parciales deben conservar al usuario que los
-- emitió. La función existente omite la columna y necesita este valor por
-- defecto para no romper el cobro dividido.
alter table public.notas_venta
  alter column emitida_por set default auth.uid();
