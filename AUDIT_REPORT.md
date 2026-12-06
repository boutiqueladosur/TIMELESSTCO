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
