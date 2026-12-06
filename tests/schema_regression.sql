-- ============================================================================
-- TIMELESS TCO V2 - Etapa 02: Pruebas de Integridad del Esquema (12 Tablas)
-- Cubre BD-01 (aislamiento, ciclo directo y ciclo transitivo 3+ nodos),
-- BD-02 (insert/update/delete/traslado en confirmado), BD-03..BD-09
-- (límite exacto vs. exceso y normalización de teléfono/correo) y H09.
-- ============================================================================

create or replace function pg_temp.assert_raises_exact(
  p_sql text,
  p_expected_sqlstate text,
  p_expected_msg text,
  p_label text
)
returns void
language plpgsql
as $$
declare
  v_state text;
  v_msg text;
begin
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics
      v_state = returned_sqlstate,
      v_msg = message_text;

    if v_state is distinct from p_expected_sqlstate then
      raise exception 'FALLO [%]: SQLSTATE obtenido "%" != esperado "%" (msg: "%").',
        p_label, v_state, p_expected_sqlstate, v_msg;
    end if;

    if position(p_expected_msg in v_msg) = 0 then
      raise exception 'FALLO [%]: mensaje obtenido "%" no contiene lo esperado "%".',
        p_label, v_msg, p_expected_msg;
    end if;

    return;
  end;

  raise exception 'FALLO [%]: se esperaba excepción [%: %] y no ocurrió.',
    p_label, p_expected_sqlstate, p_expected_msg;
end;
$$;

-- BD-01: transacción independiente para nivel de aislamiento incompatible
begin;
set transaction isolation level repeatable read;
select pg_temp.assert_raises_exact(
  $$insert into public.categories (name, slug) values ('CatRR', 'cat-rr')$$,
  'P0001', 'requiere nivel de aislamiento read committed', 'BD-01 aislamiento'
);
rollback;

begin;
set transaction isolation level read committed;

-- 1. Verificar 12 tablas
do $$
declare
  v_count integer;
begin
  select count(*) into v_count
  from pg_catalog.pg_class c
  join pg_catalog.pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r'
    and c.relname in (
      'categories', 'products', 'product_images', 'collections',
      'collection_products', 'profiles', 'site_settings', 'audit_logs',
      'legal_documents', 'orders', 'order_items', 'stock_movements'
    );
  if v_count <> 12 then
    raise exception 'FALLO 12 tablas: encontradas %', v_count;
  end if;
end;
$$;

-- BD-01: ciclo directo y ciclo transitivo de 3 categorías (A -> B -> C -> A)
insert into public.categories (id, name, slug)
values
  ('11111111-1111-1111-1111-111111111111', 'Carteras', 'carteras'),
  ('11111111-1111-1111-1111-111111111112', 'Subcarteras', 'subcarteras'),
  ('11111111-1111-1111-1111-111111111113', 'Edición Limitada', 'edicion-limitada');

update public.categories
   set parent_id = '11111111-1111-1111-1111-111111111111'
 where id = '11111111-1111-1111-1111-111111111112';

update public.categories
   set parent_id = '11111111-1111-1111-1111-111111111112'
 where id = '11111111-1111-1111-1111-111111111113';

select pg_temp.assert_raises_exact(
  $$update public.categories set parent_id = '11111111-1111-1111-1111-111111111112' where id = '11111111-1111-1111-1111-111111111111'$$,
  'P0001',
  'Referencia circular detectada',
  'BD-01 ciclo directo'
);

select pg_temp.assert_raises_exact(
  $$update public.categories set parent_id = '11111111-1111-1111-1111-111111111113' where id = '11111111-1111-1111-1111-111111111111'$$,
  'P0001',
  'Referencia circular detectada',
  'BD-01 ciclo transitivo 3 nodos'
);

insert into public.products (
  id, category_id, sku, name, slug, price_clp, sale_price_clp, stock, reserved_stock, status
)
values (
  '22222222-2222-2222-2222-222222222222',
  '11111111-1111-1111-1111-111111111111',
  'SKU-TEST-01', 'Bandolera Clásica', 'bandolera-clasica', 85000, 70000, 10, 2, 'published'
);

-- BD-02: crear primero como inquiry, insertar ítem y luego pasar a paid antes de probar bloqueos
insert into public.orders (id, order_number, status, customer_name, customer_phone, subtotal_clp, total_clp)
values
  ('33333333-3333-3333-3333-333333333331', 'ORD-2026-0001', 'inquiry', 'Cliente Uno', '+56912345678', 70000, 70000),
  ('33333333-3333-3333-3333-333333333332', 'ORD-2026-0002', 'inquiry', 'Cliente Dos', '+56987654321', 70000, 70000);

insert into public.order_items (
  id, order_id, product_id, sku_snapshot, product_name_snapshot, unit_price_clp, quantity
)
values
  ('44444444-4444-4444-4444-444444444441', '33333333-3333-3333-3333-333333333331', '22222222-2222-2222-2222-222222222222', 'SKU-TEST-01', 'Bandolera Clásica', 70000, 1),
  ('44444444-4444-4444-4444-444444444442', '33333333-3333-3333-3333-333333333332', '22222222-2222-2222-2222-222222222222', 'SKU-TEST-01', 'Bandolera Clásica', 70000, 1);

update public.orders set status = 'paid' where id = '33333333-3333-3333-3333-333333333332';

select pg_temp.assert_raises_exact(
  $$insert into public.order_items (order_id, product_id, sku_snapshot, product_name_snapshot, unit_price_clp, quantity)
    values ('33333333-3333-3333-3333-333333333332', '22222222-2222-2222-2222-222222222222', 'SKU-TEST-01', 'Bandolera Clásica', 70000, 1)$$,
  'P0001',
  'Solo se pueden insertar ítems en pedidos en estado inquiry',
  'BD-02 insert en confirmado'
);

select pg_temp.assert_raises_exact(
  $$update public.order_items set quantity = 3 where id = '44444444-4444-4444-4444-444444444442'$$,
  'P0001',
  'No se pueden modificar ítems de un pedido en estado paid',
  'BD-02 update en confirmado'
);

select pg_temp.assert_raises_exact(
  $$delete from public.order_items where id = '44444444-4444-4444-4444-444444444442'$$,
  'P0001',
  'No se pueden eliminar ítems de un pedido en estado paid',
  'BD-02 delete en confirmado'
);

select pg_temp.assert_raises_exact(
  $$update public.order_items set order_id = '33333333-3333-3333-3333-333333333331' where id = '44444444-4444-4444-4444-444444444442'$$,
  'P0001',
  'No se permite trasladar ítems entre pedidos',
  'BD-02 traslado de order_id'
);

-- BD-03 y BD-04: normalización efectiva de teléfonos y correos electrónicos
insert into public.orders (order_number, status, customer_name, customer_phone, customer_email)
values ('ORD-NORM-01', 'inquiry', 'Ana Pérez', ' +56 (9) 4455-6677 ', '  ANA.PEREZ@EJEMPLO.CL ');

do $$
declare
  v_phone text;
  v_email text;
begin
  select customer_phone, customer_email
    into v_phone, v_email
    from public.orders
   where order_number = 'ORD-NORM-01';

  if v_phone is distinct from '+56944556677' or v_email is distinct from 'ana.perez@ejemplo.cl' then
    raise exception 'Normalización BD-03/BD-04 falló: phone=%, email=%', v_phone, v_email;
  end if;
end;
$$;

select pg_temp.assert_raises_exact(
  $$insert into public.orders (order_number, customer_name, customer_phone) values ('ORD-BAD-P', 'Prueba', 'abc-123')$$,
  'P0001',
  'Formato de teléfono inválido',
  'BD-03 inválido'
);

select pg_temp.assert_raises_exact(
  $$insert into public.orders (order_number, customer_name, customer_phone, customer_email) values ('ORD-BAD-E', 'Prueba', '+56911112222', 'mal-correo')$$,
  'P0001',
  'Formato de correo electrónico inválido',
  'BD-04 inválido'
);

-- BD-05: URL insegura
select pg_temp.assert_raises_exact(
  $$update public.site_settings set instagram_url = 'javascript:alert(1)' where id = 1$$,
  '23514',
  'chk_site_settings_instagram_url',
  'BD-05'
);

-- BD-06: publicación directa bloqueada en etapa base
select pg_temp.assert_raises_exact(
  $$insert into public.legal_documents (slug, title, content_md, is_published) values ('terms', 'Términos', 'Texto', true)$$,
  'P0001',
  'Publicación legal deshabilitada en etapa base',
  'BD-06'
);

-- BD-07: privilegios en secuencias revocados para anon y authenticated
do $$
begin
  if has_sequence_privilege('anon', 'public.audit_logs_id_seq', 'USAGE,SELECT,UPDATE')
     or has_sequence_privilege('authenticated', 'public.audit_logs_id_seq', 'USAGE,SELECT,UPDATE')
     or has_sequence_privilege('anon', 'public.stock_movements_id_seq', 'USAGE,SELECT,UPDATE')
     or has_sequence_privilege('authenticated', 'public.stock_movements_id_seq', 'USAGE,SELECT,UPDATE') then
    raise exception 'BD-07 falló: privilegios inesperados en secuencias';
  end if;
end;
$$;

-- BD-08: índice compuesto presente
do $$
begin
  if not exists (
    select 1 from pg_indexes
     where schemaname = 'public'
       and tablename = 'products'
       and indexname = 'idx_products_published_featured_created'
  ) then
    raise exception 'BD-08 falló: falta idx_products_published_featured_created';
  end if;
end;
$$;

-- BD-09: aceptación del límite monetario exacto (9000000000000000) y rechazo al superarlo
insert into public.products (category_id, sku, name, slug, price_clp, status)
values ('11111111-1111-1111-1111-111111111111', 'SKU-MAX-OK', 'Límite Exacto', 'limite-exacto', 9000000000000000, 'draft');

select pg_temp.assert_raises_exact(
  $$insert into public.products (category_id, sku, name, slug, price_clp, status)
    values ('11111111-1111-1111-1111-111111111111', 'SKU-OVER', 'Caro', 'caro', 9000000000000001, 'draft')$$,
  '23514',
  'chk_products_price_clp_check',
  'BD-09 exceso'
);

-- H09: stock=6, reserved=2, available=4 -> consulta de 12 unidades deja inventario intacto
insert into public.products (
  id, category_id, sku, name, slug, price_clp, stock, reserved_stock, status
)
values (
  '77777777-7777-7777-7777-777777777771',
  '11111111-1111-1111-1111-111111111111',
  'SKU-H09-01', 'Pañuelo Seda', 'panuelo-seda', 45000, 6, 2, 'published'
);

insert into public.orders (id, order_number, status, customer_name, customer_phone, subtotal_clp, total_clp)
values ('88888888-8888-8888-8888-888888888881', 'INQ-2026-0009', 'inquiry', 'Sofía Rojas', '+56955556666', 540000, 540000);

insert into public.order_items (
  order_id, product_id, sku_snapshot, product_name_snapshot, unit_price_clp, quantity
)
values (
  '88888888-8888-8888-8888-888888888881',
  '77777777-7777-7777-7777-777777777771',
  'SKU-H09-01', 'Pañuelo Seda', 45000, 12
);

do $$
declare
  v_stock integer;
  v_res integer;
  v_avail integer;
begin
  select stock, reserved_stock, available_stock
    into v_stock, v_res, v_avail
    from public.products
   where id = '77777777-7777-7777-7777-777777777771';

  if v_stock <> 6 or v_res <> 2 or v_avail <> 4 then
    raise exception 'H09 falló: stock=%, res=%, avail=%', v_stock, v_res, v_avail;
  end if;
end;
$$;

rollback;