# Respaldo de TIMELESS TCO

## Alcance

El flujo genera un volcado lógico PostgreSQL 17 y copia los objetos de todos los
bucket de Supabase Storage. El manifiesto conserva nombres, tamaños, SHA-256 y
algunos metadatos HTTP. El volcado puede incluir datos personales, Auth y datos
internos sensibles. El archivo se cifra con age antes de subirlo a GitHub Actions.
No se publica ningún respaldo en el repositorio.

La ejecución está deshabilitada por defecto. El respaldo se programa a las
07:00 UTC diariamente en main, si se habilita la variable indicada abajo.
GitHub puede retrasar ejecuciones programadas. Los artefactos duran 14 días.
No hay copia permanente ni alerta externa configurada. La base y Storage se
capturan en momentos distintos. Evitar cambios de archivos durante una copia
si se requiere consistencia entre referencias y objetos.

Las acciones y la imagen PostgreSQL están fijadas por SHA y digest,
respectivamente. La imagen se obtuvo del índice oficial docker-library/repo-info.
Las dependencias Python se instalan desde wheels con hashes SHA-256 fijados.
Revisar estas versiones y actualizar los hashes periódicamente.

## Configuración

1. En un equipo seguro, instalar age y generar una identidad con
   age-keygen -o timeless-backup-key.txt. Guardar la clave privada cifrada en
   dos ubicaciones seguras fuera de GitHub. Conservar el destinatario público
   que empieza por age1. Nunca subir la clave privada ni pegarla en un chat.
2. En GitHub crear el entorno timeless-backup y sus secretos de entorno.
   TIMELESS_DB_URL es la URI de conexión directa o Session pooler del proyecto
   mwfmuzctogvzdttatfbh, con TLS. Usar el panel Connect de Supabase. El
   volcado necesita permisos de lectura sobre los esquemas incluidos.
3. En Storage > S3 de Supabase obtener las credenciales de servidor y guardar
   TIMELESS_STORAGE_ACCESS_KEY_ID, TIMELESS_STORAGE_SECRET_ACCESS_KEY y
   TIMELESS_STORAGE_REGION como secretos del entorno. Las claves S3 generadas
   tienen acceso amplio a Storage. Nunca usarlas en el navegador.
4. Guardar el destinatario público en TIMELESS_AGE_RECIPIENT en ese entorno.
5. Tras integrar en main, ejecutar TIMELESS encrypted backup desde Actions
   con confirm_backup marcado. La ejecución manual funciona con el horario
   desactivado. Si el entorno requiere aprobación, aprobar esa ejecución.
6. Descargar y verificar el artefacto cifrado. Solo después definir la variable
   del repositorio TIMELESS_BACKUP_ENABLED como true para habilitar el horario.
   Mantenerla ausente o en false si aún no se ha validado el respaldo real.

El workflow y el cliente Storage usan los mismos nombres TIMELESS_STORAGE_*.
Los archivos del repositorio se llaman run.sh, storage_backup.py,
test_storage.py y requirements.txt, sin sufijos de versión.
Los diagnósticos de conexión muestran códigos seguros como unexpected_project,
invalid_uri_encoding o invalid_tls_or_options, sin mostrar la URI.

Usar la conexión Session pooler en el puerto 5432 si la conexión directa no
es accesible. Codificar los caracteres especiales de la contraseña en la URI.
El contenedor recibe archivos libpq temporales con permisos 0600. Nunca
guardar la URI en el repositorio. Confirmar permisos de lectura en todos los
esquemas que se van a respaldar y limitar el acceso al entorno de GitHub.
El flujo aborta si falla una descarga o la verificación de integridad.
Los errores de Storage registran tipo y estado HTTP cuando están disponibles.
Revisar la duración de las ejecuciones y sus fallos desde Actions.

## Recuperación

Descargar el artefacto desde Actions, descomprimir el ZIP y descifrar
timeless-backup.tar.age en un equipo confiable con
age -d -i timeless-backup-key.txt -o backup.tar timeless-backup.tar.age.
Extraer únicamente en un directorio privado y revisar el contenido antes de
restaurar. Con Python ejecutar verify_storage.py sobre la carpeta storage.
El volcado se inspecciona con pg_restore --list database.dump.

Para un proyecto real, crear un proyecto Supabase aislado y seguir la guía
oficial de migración y restauración. Un volcado completo contiene esquemas
gestionados por Supabase y puede requerir adaptar el procedimiento, permisos,
extensiones y datos de Auth. No ejecutar pg_restore directamente sobre
producción ni aplicar el volcado completo a un proyecto Supabase existente.
Las fotos deben volver a subirse mediante la API de Storage al bucket y ruta
originales. El manifiesto relaciona cada bucket y ruta con blobs/<sha256>.
Recrear la configuración de buckets y revisar políticas, usuarios, referencias
y permisos antes de considerar recuperado el servicio. Las claves del proyecto,
configuración de Auth y funciones Edge requieren respaldo separado.

## Pruebas

El flujo TIMELESS backup tests ejecuta pruebas de Storage con datos simulados
y una restauración cifrada de PostgreSQL 17 en un contenedor desechable. No
accede a producción. Una prueba sintética exitosa no demuestra que el proyecto
real se pueda restaurar. Programar una prueba mensual en un proyecto aislado
con un respaldo real y revisar la integridad del catálogo y sus fotos.

Referencias oficiales

- https://supabase.com/docs/guides/platform/backups
- https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore
- https://supabase.com/docs/guides/storage/s3/authentication
