-- ============================================================================
-- Prueba independiente de concurrencia sobre pg_advisory_xact_lock(20261205, 1)
-- Ejecutar con dos sesiones o pgbench: pgbench -n -c 2 -t 20 -f concurrency_advisory_check.sql <bd>
-- ============================================================================

begin;
set transaction isolation level read committed;

-- Adquiere el mismo advisory lock transaccional que check_category_hierarchy_cycle()
select pg_advisory_xact_lock(20261205, 1);

-- Si otra sesión intenta adquirir el mismo lock en paralelo, esperará hasta COMMIT/ROLLBACK
select pg_sleep(0.05);

commit;