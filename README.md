# Luxury · Sistema de gestión del restaurante

**Abrir Luxury.cmd** inicia la compilación web conectada al Supabase existente. Requiere Python 3 y un navegador. Usa una cuenta activa del restaurante.

Para editar el código en Visual Studio Code, abre **Luxury-SIG.code-workspace**. Selecciona **Luxury en Chrome con Supabase** en Ejecutar y depurar. Este proyecto se verificó con Flutter 3.44.4 y Dart 3.12.2. Si tienes varias instalaciones de Flutter, usa la versión indicada.

## Publicar en GitHub y Vercel

Descomprime el ZIP y usa como raíz del repositorio la carpeta que contiene `vercel.json`, `web-conectado`, `luxury-flutter-fuente` y `supabase`.

1. Crea un repositorio vacío en GitHub. Desde la raíz del proyecto, ejecuta estos comandos con la URL de tu repositorio.

   ```powershell
   git init -b main
   git add .
   git commit -m "Preparar Luxury para Vercel"
   git remote add origin https://github.com/TU-USUARIO/Luxury-SIG.git
   git push -u origin main
   ```

2. En Vercel, abre **Add New → Project**, importa el repositorio de GitHub y deja **Root Directory** en la raíz del repositorio. Pulsa **Deploy**. El archivo `vercel.json` selecciona **Other**, omite la instalación y la compilación, y publica únicamente `web-conectado`.
3. Abre la URL del despliegue e inicia sesión con una cuenta activa del restaurante para comprobar la conexión con Supabase. La compilación ya incluye la URL y la clave pública del proyecto existente.

Vercel despliega los cambios enviados a la rama de producción. Si modificas el código Flutter, sigue **Reconstruir y verificar** y sube en el mismo commit el código y la carpeta `web-conectado` actualizada.

Consulta las guías oficiales de [GitHub](https://docs.github.com/en/migrations/importing-source-code/using-the-command-line-to-import-source-code/adding-locally-hosted-code-to-github?platform=windows) y [Vercel](https://vercel.com/docs/git/vercel-for-github).

## Flujos de trabajo

- **Mesero** elige una mesa de forma explícita, filtra la carta sin perder la comanda y consulta desde la campana qué platos de sus pedidos están listos. Al pulsar un aviso, confirma la recepción de los platos incluidos. La campana y la columna «Listas para servir» de Cocina se actualizan con el estado registrado. Puede conservar los flujos existentes de para llevar y delivery desde Mesas.
- **Cocina y Jefatura de cocina** ven en cada columna los productos de esa etapa. Los consumos nuevos conservan su hora de ingreso y los productos entregados se consultan en el historial.
- **Caja** valida importes con dos decimales, conserva los códigos de operación como texto y muestra la confirmación después de registrar el cobro. La actividad y los recibos internos admiten filtros de fecha en hora de Lima.
- **Administración y Gerencia** consultan pedidos de los últimos siete días. Administración guarda las fotos de los platillos en `platillos.foto_url` y las fotos de los insumos en `insumos.imagen_url`.
- La aplicación conserva los colores, tipografías y recursos visuales de Luxury. Las entradas de sección, tarjetas, menús y avisos tienen movimiento y respetan la preferencia de movimiento reducido.

`Luxury.html` es la demostración independiente que venía en el ZIP original. Los cambios de esta versión están en la aplicación Flutter y su compilación web.

## Supabase

La distribución de las comandas y el gráfico del resumen de Administración usan el esquema existente. La corrección de apertura de caja usa la migración `supabase/migrations/20261122200000_Abrir_turno_caja_en_hora_de_Lima.sql`. Si vas a aplicarla manualmente, copia solo ese archivo al SQL Editor del proyecto SBLuxury y ejecútalo completo. La instalación actualiza la función de turnos. Luego vuelve a **Administración → Control de caja**, selecciona el cajero y abre el turno desde Luxury.

La configuración pública existente está en `luxury-flutter-fuente/config/supabase.public.json`. Las migraciones están en `supabase/migrations` y la función de cuentas en `supabase/functions/manage-staff`.

- La API de autenticación respondió a la revisión de solo lectura. Varias tablas y columnas se verificaron con consultas de cero filas.
- Los cambios de nombre y datos personales usan los permisos existentes de `usuarios`. El alta y los cambios de acceso siguen dependiendo de la Edge Function `manage-staff`.
- Publica el contenido de `supabase/functions/manage-staff/index.ts` como una Edge Function llamada `manage-staff`. Supabase proporciona las variables de conexión reservadas `SUPABASE_*`. La gestión de perfiles y contraseñas no requiere un proveedor de correo.
- En **Administración → Usuarios y roles**, un administrador activo edita los perfiles y asigna contraseñas iniciales o de reemplazo al personal operativo. El empleado entra con la contraseña asignada y debe cambiarla en su siguiente inicio. Gerencia conserva sus pantallas de operación y auditoría.
- La migración de imágenes inicial ya se aplicó en SBLuxury. La migración posterior conserva las fotos de platillos en `foto_url` y retira `platillos.imagen_url` después de verificar que las fotos estén a salvo. Usa esta compilación antes de ejecutar esa migración SQL.
- La recepción de inventario usa `recibir_solicitud_reabastecimiento`. El SQL incluido valida el rol y bloquea la solicitud durante la recepción. La prueba con una cuenta real queda pendiente.

### Límite de intentos de acceso

El inicio de sesión muestra una advertencia al tercer intento con credenciales incorrectas. El cuarto activa una pausa de 15 minutos para ese correo en el mismo navegador, incluso si se recarga la página. Un acceso con credenciales válidas reinicia el contador. Los errores de conexión y de servicio no consumen intentos.

Para extender el bloqueo de contraseña a todos los dispositivos, el proyecto necesita el hook **Password Verification Attempt**, disponible en Supabase Team y Enterprise. En esos planes, aplica `supabase/migrations/20261122210000_Limitar_intentos_de_acceso.sql` y configura **Authentication → Hooks → Password Verification Attempt** para usar la función de PostgreSQL `public.luxury_password_verification_attempt`. El hook respeta las sesiones que ya están abiertas. En el plan Free, el límite de Luxury se aplica en el navegador.

## Reconstruir y verificar

Desde `luxury-flutter-fuente`, con el Flutter compatible en el PATH.

```powershell
flutter pub get
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn --dart-define-from-file=config/supabase.public.json "--output=$(Split-Path $PWD)\web-conectado"
```

La ruta de salida debe ser absoluta. Con `../web-conectado`, Flutter 3.41.9 en Windows falla al escribir los shaders.

Para ejecutar la compilación sin abrir una ventana desde el script, usa `python servidor_local.py --sin-abrir` en la carpeta raíz.
