# CREATE_INQUIRY — contrato V1.0

Implementación instalada en el proyecto independiente ulfjwgabopegkadpaxem. No autorizada para producción. Migración canónica 20261205000003_create_inquiry.sql.

## Entrada
public.create_inquiry(p_customer_name text, p_customer_phone text, p_customer_email text default null, p_items jsonb default '[]', p_customer_notes text default null, p_shipping_region text default null, p_shipping_commune text default null, p_idempotency_key uuid default null) returns jsonb.
Nombre 2–120 caracteres recortado, teléfono obligatorio normalizado por función existente, correo opcional hasta 254, notas hasta 1000, región/comuna hasta 80. UUID de idempotencia obligatorio (generar aleatoriamente en cliente/backend; no se valida entropía en BD). Items arreglo JSONB 1–30 objetos exclusivos product_id UUID y quantity entero 1–100, máximo 300 unidades, sin duplicados ni campos adicionales; representación JSONB textual <=16384 bytes. Límite HTTP original debe aplicarse también en Edge.

## Reglas
READ COMMITTED obligatorio. SHA-256 nativo sobre JSONB canónico con ítems ordenados y contacto normalizado. Bloqueo asesor transaccional por clave antes de consultar pedido; índice único parcial idempotency_key. Misma clave/huella devuelve datos almacenados sin nueva cuota, detalle ni auditoría; distinta huella rechaza RPC-12. La implementación actual reconstruye respuesta de replay desde estado y datos actuales del pedido: antes de introducir cambios de estado o edición de ítems se debe definir y probar la semántica de replay histórico (flags de reserva/despacho no deben confundirse con estado vigente). No se certifica concurrencia.

Cuota por teléfono canónico sin +: 3 nuevas en 10 minutos y 15 en 24 horas, bloqueo asesor por teléfono, evento solo tras inserción válida y rollback atómico. Registros de cuota contienen teléfono canónico; no son anónimos. Limpieza actual por teléfono al nueva solicitud; pendiente política global de retención/purga y protección Edge (IP, CAPTCHA, límites de entrada). No se considera identidad verificada.

Productos status published y categoría directa activa; permite stock cero o insuficiente. Precio coalesce(sale_price_clp,price_clp), captura de cada ítem en estructura local, total numeric validado contra public.max_clp_amount(), 9.000.000.000.000.000 CLP. Detalle conserva SKU, nombre, precio, cantidad; subtotal generado por BD. Correlativo privado nextval, año America/Santiago, mínimo seis dígitos sin truncamiento, saltos permitidos. Estado inquiry, discount_clp=shipping_clp=0 (no implica envío gratuito), total=subtotal, sin modificar stock ni generar movimientos. Auditoría INSERT orders sin duplicar PII en metadata.

## Salida
JSONB success, order_id, order_number, status, items_count, total_quantity, subtotal_clp, total_clp, shipping_pending=true, inventory_reserved=false, availability_confirmed=false; idempotent_replay=true en repetición. Flags corresponden a intención de consulta, no promesa de disponibilidad. No se retorna contacto.

## Seguridad
public.create_inquiry SECURITY INVOKER; private.create_inquiry_internal SECURITY DEFINER (propietario postgres), search_path pg_catalog, pg_temp; nombres de objetos calificados. Solo backend service_role tiene EXECUTE en ambos y USAGE private; auxiliares, tablas y secuencias privadas sin acceso directo. anon/authenticated denegados. RLS habilitado en todas las 13 tablas de negocio/control. No exponer private en Data API; configuración efectiva API/Edge todavía por verificar. No exponer credenciales servidor al navegador. La autorización es del backend, no una autenticación individual del cliente.

## Evidencia
Suite base, límites adicionales y denegaciones ejecutados por separado con rollback. H09-01..13 y 15..24 aprobados en alcance ensayado; H09-14 pendiente, BD-01 parcial. No equivale a cobertura exhaustiva de todas las variantes ni certificación de seguridad. Antes de reserve_order revisar replay tras transición, retención y concurrencia real.
