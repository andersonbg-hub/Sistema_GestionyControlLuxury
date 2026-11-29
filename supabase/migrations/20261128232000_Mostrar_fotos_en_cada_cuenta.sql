-- La app localiza cada foto listando las carpetas de employee-profiles. Solo
-- Administración podía listarlas, así que las demás cuentas quedaban sin foto.
-- Todo el personal activo puede leer el listado; subir, reemplazar y borrar
-- conservan sus permisos. El bucket ya es público para quien conoce el enlace.
create or replace function public.es_personal_activo()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.usuarios
    where id = auth.uid() and activo
  );
$$;

revoke all on function public.es_personal_activo() from public, anon;
grant execute on function public.es_personal_activo() to authenticated;

drop policy if exists employee_profile_staff_read on storage.objects;
create policy employee_profile_staff_read
on storage.objects for select to authenticated
using (
  bucket_id = 'employee-profiles'
  and public.es_personal_activo()
);
