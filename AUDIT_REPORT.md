# AUDIT_REPORT — TIMELESS TCO V2

Fecha: 2026-12-05 (Chile). Proyecto independiente: `ulfjwgabopegkadpaxem`, PostgreSQL 17.12. No autorización de producción. No se intervino la tienda original ni el frontend.

## Trazabilidad

| Ruta canónica | Fuente exacta |
|---|---|
| supabase/migrations/20261205000001_timeless_tco_v2_schema.sql | 20261205000001_timeless_tco_v2_schema.sql, 743 líneas recuperadas del archivo usado en apply_migration; nombre remoto timeless_tco_v2_schema |
| supabase/migrations/20261205000002_restrict_service_role.sql | SQL ejecutado en apply_migration restrict_service_role, incluida aserción transaccional |
| tests/schema_regression.sql | schema_regression.sql, 287 líneas, fuente de la regresión ejecutada con adaptación del transporte |
| tests/concurrency_advisory_check.sql | concurrency_advisory_check.sql, 15 líneas; no ejecutado como pgbench |

Se conservan los SQL fuente recuperados por contenido; no se presume equivalencia con variantes nominales (1), _2 o _3 no comparadas byte a byte. Los nombres de archivo canónicos son locales; no se afirma que coincidan con los timestamps del historial remoto. La regresión íntegra original no pasó como una sola llamada MCP: se describe la adaptación abajo.

## Evidencia de ejecución

### Migración base
```json
[{"public_tables":0}]
{"success":true}
```
12 tablas de public, todas con RLS true, forced false, privilegios efectivos anon/authenticated false. Tablas: categories, products, product_images, collections, collection_products, profiles, site_settings, audit_logs, legal_documents, orders, order_items, stock_movements.

### Regresión
Primera llamada completa: ERROR 25001: SET TRANSACTION ISOLATION LEVEL must be called before any query.
SHOW transaction_isolation: [{"transaction_isolation":"read committed"}].
Se ejecutó el bloque principal de la fuente, iniciando BEGIN antes de crear pg_temp.assert_raises_exact, omitiendo el bloque independiente REPEATABLE READ y el SET TRANSACTION del bloque principal, y agregando SELECT 'MAIN_REGRESSION_PASSED' AS result antes de ROLLBACK.
Resultado real inicial y repetición posterior a BD-10:
```json
[{"result":"MAIN_REGRESSION_PASSED"}]
```
No es un log psql sentencia por sentencia.

### ACL, objetos y BD-11
PUBLIC sin asignaciones ACL en 12 tablas y 2 secuencias; anon/authenticated sin privilegios efectivos evaluados. Secuencias audit_logs_id_seq y stock_movements_id_seq: ACL {postgres=rwU/postgres}.
```json
[{"tables_count":12,"functions_count":16,"triggers_count":18,"enum_count":4}]
```
15 funciones propias: SECURITY INVOKER, EXECUTE falso para PUBLIC/anon/authenticated. 18 triggers no internos habilitados O.
Función adicional public.rls_auto_enable(): propietario postgres, SECURITY DEFINER, search_path=pg_catalog, retorna event_trigger; ACL null, permisos EXECUTE por defecto. Evento ensure_rls único asociado, ddl_command_end, O, tags CREATE TABLE, CREATE TABLE AS, SELECT INTO. Restringida a public, identificadores %I, activa RLS; captura errores y registra LOG sin necesariamente abortar. No invocable como RPC ordinaria. Inspección estructural favorable; ensayo funcional de creación no realizado. Conservar infraestructura y RLS explícito.

### BD-10
Antes: [{"current_user":"postgres","service_bypassrls":true,"memberships":[],"policies":0,"views":0,"protected_owned_tables":12}].
ACL previo de las 12 tablas: {postgres=arwdDxtm/postgres,service_role=Dxtm/postgres}.
Migración correctiva: {"success":true}.
Después: las 12 tablas tienen ACL {postgres=arwdDxtm/postgres}, RLS true y can_truncate, can_reference, can_trigger, can_maintain false (48/48).
```json
[{"tables_count":12,"rls_enabled_count":12,"service_role_access_count":0,"anon_access_count":0,"authenticated_access_count":0,"public_access_count":0}]
[{"categories":0,"products":0,"orders":0,"order_items":0,"product_images":0,"collections":0,"collection_products":0,"profiles":0,"audit_logs":0,"stock_movements":0,"legal_documents":0,"site_settings":1,"policies":0}]
```
service_role conserva BYPASSRLS por diseño, no los privilegios de tabla evaluados. No se modificaron roles globales ni esquemas internos.

### BD-01 aislamiento
SQL: BEGIN ISOLATION LEVEL REPEATABLE READ; INSERT INTO public.categories(name,slug) VALUES ('CatRR','cat-rr'); ROLLBACK;
Salida: ERROR P0001: La modificación de jerarquías en categories requiere nivel de aislamiento read committed (actual: repeatable read).
CONTEXT: PL/pgSQL function public.check_category_hierarchy_cycle() line 6 at RAISE.
La llamada abortó; no se obtuvo confirmación explícita de ROLLBACK. Definición instalada contiene pg_advisory_xact_lock(20261205, 1), sin perform 1 from public.categories.

### BD-01 concurrencia
Dos intentos MCP con Promise.allSettled, transacciones READ COMMITTED, inserciones de categorías distintas y ROLLBACK. A mantiene espera programada; B inspecciona pg_locks y mide inserción.
```json
{"trial":1,"A":{"pid":39368,"acquired_at":"2026-12-06 01:09:44.826096+00","pg_sleep":""},"B":{"pid":39369,"isolation":"read committed","other_lock_holders":null,"elapsed_ms":6.69}}
{"trial":2,"A":{"pid":39388,"lock_acquired":"2026-12-06 01:09:59.191196+00","pg_sleep":""},"B":{"pid":39389,"isolation":"read committed","other_lock_holders":null,"elapsed_ms":1.75}}
[{"categories_count":0,"test_rows":0}]
```
Esperas programadas 4 y 8 segundos; PIDs distintos pero no se observó contención. Posible serialización del adaptador, no demostrada. No se ejecutó pgbench ni se demostró rechazo de ciclos concurrentes. No se dispone de conexión directa configurada para prueba coordinada; no certificar BD-01. El script de bloqueo solo mide contención, no rechazo de ciclos ni RPC comercial. Pendiente prueba directa con dos transacciones simultáneas, observación pg_locks/pg_stat_activity, liberación y ciclo concurrente, limpieza de fixtures.

## Dictamen
| Control | Estado |
|---|---|
| BD-01 | Parcial: aislamiento y ciclos secuenciales aprobados; concurrencia pendiente |
| BD-02 a BD-09 | Aprobados en regresión principal |
| BD-10 | Aprobado: revocación y regresión verificadas |
| BD-11 | Aprobado estructuralmente |
| H09 | Parcial: consulta 12 unidades, stock 6, reservado 2, disponible 4 intactos; RPC pendiente |
| Producción | No autorizada |

10/12 aprobados en alcance indicado; 2 parciales. Próximo paso: prueba simultánea concluyente, RPC create_inquiry y validación H09. No se certifica producción.


## Etapa comercial — create_inquiry (5 diciembre 2026 Chile)
Migración canónica 20261205000003_create_inquiry.sql: reconstrucción exacta del SQL aplicado desde segundo borrador recibido (17293 caracteres originales), con correcciones de sintaxis COALESCE/GREATEST/UNNEST, READ COMMITTED obligatorio, validación separada JSON array vacío, límite previo de longitud quantity, revocación de schema service_role seguida de USAGE, RLS privada, revocación de auxiliares. SHA256 nativo; pgcrypto ya en extensions. Sin modificar las migraciones 01/02. Regresión original comercial recuperada del mismo borrador (10388 caracteres); se anexan los dos bloques adicionales ejecutados, cada uno con su propia transacción. Ejecutar en proyecto de pruebas vacío como postgres, con assertions habilitadas y stop-on-error; no producción.

### Evidencia registrada
Prueba previa migración+regresión reversible: [{"result":"CREATE_INQUIRY_REGRESSION_PASSED"}]; posterior a rollback: [{"private_schema":null,"orders_count":0}].
apply_migration create_inquiry: {"success":true}.
Regresión comercial instalada: [{"result":"CREATE_INQUIRY_REGRESSION_PASSED"}].
Límites extendidos: [{"result":"H09_EXTENDED_LIMITS_PASSED"}].
Denegaciones reales: [{"result":"H09_ROLE_DENIALS_PASSED"}].
Regresión principal adaptada (ver sección anterior): [{"result":"MAIN_REGRESSION_PASSED"}].
BD-10: [{"tables_count":12,"rls_enabled":12,"residual_admin_permissions":0,"direct_dml_permissions":0}].
Limpieza: [{"orders":0,"order_items":0,"products":0,"categories":0,"audit_logs":0,"stock_movements":0,"rate_events":0,"settings":1}].
Secuencias pueden avanzar aunque haya rollback.

### Cobertura H09
01–05: 12 unidades a 45000 = 540000; stock 6, reservado 2, disponible 4, sin movimientos.
06–10: precio/campos no permitidos, borrador, cantidad cero, replay secuencial, carrito mixto inválido.
11–13: ejecución real service_role, denegación SELECT/INSERT orders a anon/authenticated/service_role, auditoría.
14: PENDIENTE idempotencia concurrente; no sesiones simultáneas verificadas.
15–17: conflicto, categoría inactiva, límites 30/31,100/101,300/301, >16KiB, duplicados.
18: 3/10 min y 15/24h (14 eventos históricos simulados, llamadas reales 15/16), mismo teléfono con/sin +, replay y fallos sin cuota. No prueba concurrente.
19–24: oferta, agotado, snapshot de precio tras cambio catálogo, exceso monetario línea/total, campos desconocidos, denegación real RPC pública/privada anon/authenticated; lectura tabla privada denegada también service_role.
23/24 aprobados en alcance ensayado, no certificación integral. Assertions de suite original no son pruebas exhaustivas de todos los casos. Los tres marcadores se obtuvieron en llamadas separadas.

### Seguridad
4 funciones nuevas: search_path pg_catalog, pg_temp. Solo public.create_inquiry (INVOKER) y private.create_inquiry_internal (DEFINER) ejecutables por service_role; anon/authenticated no. Auxiliares no ejecutables por estos tres roles. 13 tablas con RLS; service_role sin permisos directos evaluados. Security Advisor: 0 errores reportados, 2 WARN (0028/0029 public.rls_auto_enable(), retorna event_trigger, inspección estructural previa; no se declara falso positivo definitivo), 13 INFO 0008 (RLS sin políticas, intencional). No cambiar infraestructura ni añadir políticas abiertas para silenciar avisos.
Referencias: https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy ; https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable ; https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable .

### Dictamen vigente (sustituye estado anterior)
BD-02..10 aprobados; BD-11 estructural; BD-01 parcial por contención/ciclos concurrentes. H09 parcial por H09-14. Pendientes Edge, exposición API efectiva, retención global de cuotas, semántica replay tras futuras transiciones de pedido, prueba simultánea real. No producción. No cambios al frontend ni tienda original. reserve_order no implementada.
