-- Ejecutar exclusivamente en entorno QA vacío, postgres, assertions activadas, stop-on-error.
-- Tres bloques independientes ejecutados por separado; cada bloque revierte sus fixtures.
begin;

insert into public.categories (id, name, slug, is_active)
values
  ('11111111-1111-4111-8111-111111111101', 'Cat Activa H09', 'cat-activa-h09', true),
  ('11111111-1111-4111-8111-111111111102', 'Cat Inactiva H09', 'cat-inactiva-h09', false);

insert into public.products (
  id, category_id, sku, name, slug, price_clp, sale_price_clp, stock, reserved_stock, status
)
values
  ('77777777-7777-4777-8777-777777777771', '11111111-1111-4111-8111-111111111101',
   'SKU-H09-01', 'Anillo H09', 'anillo-h09', 45000, null, 6, 2, 'published'::public.product_status),
  ('77777777-7777-4777-8777-777777777772', '11111111-1111-4111-8111-111111111101',
   'SKU-H09-02', 'Dije Oferta', 'dije-oferta', 100000, 75000, 10, 0, 'published'::public.product_status),
  ('77777777-7777-4777-8777-777777777773', '11111111-1111-4111-8111-111111111101',
   'SKU-H09-03', 'Pulsera Agotada', 'pulsera-agotada', 30000, null, 0, 0, 'published'::public.product_status),
  ('77777777-7777-4777-8777-777777777774', '11111111-1111-4111-8111-111111111101',
   'SKU-H09-04', 'Borrador', 'borrador-h09', 20000, null, 10, 0, 'draft'::public.product_status),
  ('77777777-7777-4777-8777-777777777775', '11111111-1111-4111-8111-111111111102',
   'SKU-H09-05', 'Cat Inactiva Prod', 'cat-inactiva-prod', 25000, null, 10, 0, 'published'::public.product_status);

-- Ejecución real bajo rol service_role (H09-01..H09-05, H09-11, H09-13)
do $$
declare
  v_res jsonb;
  v_oid uuid;
  v_p record;
begin
  perform set_config('role', 'service_role', true);

  select public.create_inquiry(
    'María González',
    '+56912345678',
    'maria@example.com',
    '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":12}]'::jsonb,
    'Consultar disponibilidad',
    'La Araucanía',
    'Temuco',
    'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'::uuid
  ) into v_res;

  perform set_config('role', 'postgres', true);

  assert (v_res->>'success')::boolean = true, 'H09-01: debe retornar success=true';
  assert (v_res->>'order_number') ~ '^INQ-[0-9]{4}-[0-9]{6,}$', 'H09-01: formato order_number inválido';
  assert (v_res->>'subtotal_clp')::bigint = 540000, 'H09-01: subtotal esperado 540000';
  assert (v_res->>'total_clp')::bigint = 540000, 'H09-01: total esperado 540000';
  assert (v_res->>'inventory_reserved')::boolean = false, 'H09-01: no debe reservar inventario';

  select stock, reserved_stock, available_stock
    into v_p
    from public.products
   where id = '77777777-7777-4777-8777-777777777771';

  assert v_p.stock = 6, 'H09-02: stock físico alterado';
  assert v_p.reserved_stock = 2, 'H09-03: stock reservado alterado';
  assert v_p.available_stock = 4, 'H09-04: stock disponible alterado';
  assert not exists (select 1 from public.stock_movements), 'H09-05: no debe generar movimientos';

  v_oid := (v_res->>'order_id')::uuid;
  assert exists (
    select 1 from public.audit_logs
     where table_name = 'orders'
       and record_id = v_oid::text
       and action = 'INSERT'
       and actor_id is null
       and actor_role is null
       and (metadata->>'operation') = 'create_inquiry'
       and (metadata->>'inventory_changed')::boolean = false
  ), 'H09-13: auditoría esperada no generada';
end;
$$;

-- H09-09 y H09-15 bajo service_role
do $$
declare
  v_res1 jsonb;
  v_res2 jsonb;
begin
  perform set_config('role', 'service_role', true);

  select public.create_inquiry(
    'María González',
    '+56912345678',
    'maria@example.com',
    '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":12}]'::jsonb,
    'Consultar disponibilidad',
    'La Araucanía',
    'Temuco',
    'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'::uuid
  ) into v_res1;

  select public.create_inquiry(
    'María González',
    '+56912345678',
    'maria@example.com',
    '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":12}]'::jsonb,
    'Consultar disponibilidad',
    'La Araucanía',
    'Temuco',
    'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'::uuid
  ) into v_res2;

  begin
    perform public.create_inquiry(
      'Otro Nombre',
      '+56912345678',
      'maria@example.com',
      '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":12}]'::jsonb,
      'Consultar disponibilidad',
      'La Araucanía',
      'Temuco',
      'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'::uuid
    );
    raise exception 'H09-15: debió fallar por conflicto de idempotencia';
  exception when others then
    if sqlerrm not like '%RPC-12%' then
      raise;
    end if;
  end;

  perform set_config('role', 'postgres', true);

  assert v_res1->>'order_id' = v_res2->>'order_id', 'H09-09: debe devolver mismo order_id';
  assert (select count(*) from public.orders where idempotency_key = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'::uuid) = 1,
    'H09-09: no debe duplicar pedidos';
end;
$$;

-- H09-06/23, H09-07, H09-08, H09-16, H09-19..21, H09-10, H09-12, H09-18, H09-24
do $$
declare
  v_res jsonb;
  v_oid uuid;
  v_snap bigint;
  v_before_orders bigint;
  v_before_items bigint;
begin
  perform set_config('role', 'service_role', true);

  begin
    perform public.create_inquiry(
      'Test User', '+56911111111', null,
      '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":1,"price_clp":10}]'::jsonb,
      null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeee1'::uuid
    );
    raise exception 'H09-06/23: debió rechazar campo price_clp';
  exception when others then
    if sqlerrm not like '%RPC-09%' then raise; end if;
  end;

  begin
    perform public.create_inquiry(
      'Test User', '+56911111111', null,
      '[{"product_id":"77777777-7777-4777-8777-777777777774","quantity":1}]'::jsonb,
      null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeee2'::uuid
    );
    raise exception 'H09-07: debió rechazar producto no publicado';
  exception when others then
    if sqlerrm not like '%RPC-06%' then raise; end if;
  end;

  begin
    perform public.create_inquiry(
      'Test User', '+56911111111', null,
      '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":0}]'::jsonb,
      null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeee3'::uuid
    );
    raise exception 'H09-08: debió rechazar cantidad 0';
  exception when others then
    if sqlerrm not like '%RPC-08%' then raise; end if;
  end;

  begin
    perform public.create_inquiry(
      'Test User', '+56911111111', null,
      '[{"product_id":"77777777-7777-4777-8777-777777777775","quantity":1}]'::jsonb,
      null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeee4'::uuid
    );
    raise exception 'H09-16: debió rechazar categoría inactiva';
  exception when others then
    if sqlerrm not like '%RPC-07%' then raise; end if;
  end;

  select public.create_inquiry(
    'Cliente Oferta', '+56922222222', null,
    '[
      {"product_id":"77777777-7777-4777-8777-777777777772","quantity":2},
      {"product_id":"77777777-7777-4777-8777-777777777773","quantity":1}
    ]'::jsonb,
    null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeee5'::uuid
  ) into v_res;

  perform set_config('role', 'postgres', true);
  assert (v_res->>'subtotal_clp')::bigint = 180000, 'H09-19/20: subtotal esperado 180000';
  v_oid := (v_res->>'order_id')::uuid;

  update public.products set sale_price_clp = 50000 where id = '77777777-7777-4777-8777-777777777772';
  select unit_price_clp into v_snap
    from public.order_items
   where order_id = v_oid and product_id = '77777777-7777-4777-8777-777777777772';
  assert v_snap = 75000, 'H09-21: snapshot unit_price_clp no debe cambiar tras actualizar producto';

  select count(*) into v_before_orders from public.orders;
  select count(*) into v_before_items from public.order_items;

  perform set_config('role', 'service_role', true);
  begin
    perform public.create_inquiry(
      'Carrito Mixto', '+56933333333', null,
      '[
        {"product_id":"77777777-7777-4777-8777-777777777771","quantity":1},
        {"product_id":"77777777-7777-4777-8777-777777777774","quantity":1}
      ]'::jsonb,
      null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeee6'::uuid
    );
    raise exception 'H09-10: debió fallar por ítem no publicado';
  exception when others then
    if sqlerrm not like '%RPC-06%' then raise; end if;
  end;

  perform set_config('role', 'postgres', true);
  assert (select count(*) from public.orders) = v_before_orders, 'H09-10: no debe persistir orden parcial';
  assert (select count(*) from public.order_items) = v_before_items, 'H09-10: no debe persistir ítems parciales';

  -- H09-18: 3 consultas nuevas en 10 min por teléfono canónico (con y sin +), 4ta bloqueada
  perform set_config('role', 'service_role', true);
  perform public.create_inquiry('U1', '+56944444444', null,
    '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":1}]'::jsonb,
    null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeee11'::uuid);
  perform public.create_inquiry('U1', '56944444444', null,
    '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":1}]'::jsonb,
    null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeee12'::uuid);
  perform public.create_inquiry('U1', '+56944444444', null,
    '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":1}]'::jsonb,
    null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeee13'::uuid);

  begin
    perform public.create_inquiry('U1', '+56944444444', null,
      '[{"product_id":"77777777-7777-4777-8777-777777777771","quantity":1}]'::jsonb,
      null, null, null, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeee14'::uuid);
    raise exception 'H09-18: debió bloquear 4ta consulta nueva en 10 minutos';
  exception when others then
    if sqlerrm not like '%RATE_LIMIT%' then raise; end if;
  end;

  perform set_config('role', 'postgres', true);

  -- H09-11, H09-12, H09-24: Denegación real a anon en RPC, función privada y tabla
  assert not has_function_privilege('anon', 'public.create_inquiry(text,text,text,jsonb,text,text,text,uuid)', 'EXECUTE'),
    'H09-11: anon no debe tener EXECUTE en public.create_inquiry';
  assert not has_function_privilege('anon', 'private.create_inquiry_internal(text,text,text,jsonb,text,text,text,uuid)', 'EXECUTE'),
    'H09-24: anon no debe tener EXECUTE en private.create_inquiry_internal';
  assert not has_table_privilege('anon', 'public.orders', 'INSERT'),
    'H09-12: anon no debe tener INSERT directo en public.orders';
end;
$$;

select 'CREATE_INQUIRY_REGRESSION_PASSED' as result;

rollback;


begin;
insert into public.categories(id,name,slug) values ('11111111-1111-4111-8111-111111111199','H09 extended','h09-extended');
insert into public.products(id,category_id,sku,name,slug,price_clp,status)
select ('99999999-9999-4999-8999-'||lpad(i::text,12,'0'))::uuid,'11111111-1111-4111-8111-111111111199','EXT-'||i,'Fixture '||i,'fixture-'||i,case when i>=32 then public.max_clp_amount() else 100 end,'published' from generate_series(1,33) i;
do $$
declare a jsonb; b jsonb; r jsonb; k uuid:=gen_random_uuid(); c bigint; rec record; v_phone text; v_items jsonb;
begin
 select jsonb_agg(jsonb_build_object('product_id',id,'quantity',10) order by id) into a from public.products where sku like 'EXT-%' and split_part(sku,'-',2)::int<=30;
 perform set_config('role','service_role',true);
 r:=public.create_inquiry('Fixture limits','+56988880001',null,a,null,null,null,k);
 if (r->>'items_count')::int is distinct from 30 or (r->>'total_quantity')::int is distinct from 300 then raise exception 'H09-17 positive failed'; end if;
 perform set_config('role','postgres',true);
 select count(*) into c from private.inquiry_phone_rate_limits;
 perform set_config('role','service_role',true);
 r:=public.create_inquiry('Fixture limits','56988880001',null,a,null,null,null,k);
 if (r->>'idempotent_replay')::boolean is distinct from true then raise exception 'replay failed'; end if;
 perform set_config('role','postgres',true);
 if (select count(*) from private.inquiry_phone_rate_limits)<>c then raise exception 'replay consumed quota'; end if;
 select jsonb_agg(jsonb_build_object('product_id',id,'quantity',case when sku='EXT-1' then 100 when sku='EXT-2' then 100 else 100 end)) into b from public.products where sku in ('EXT-1','EXT-2','EXT-3');
 perform set_config('role','service_role',true);
 r:=public.create_inquiry('Fixture max','+56988880002',null,b,null,null,null,gen_random_uuid());
 if (r->>'total_quantity')::int is distinct from 300 then raise exception '100 each failed'; end if;
 perform set_config('role','postgres',true);
 for rec in select * from (values
 ('31 products',a||jsonb_build_array(jsonb_build_object('product_id','99999999-9999-4999-8999-000000000031','quantity',1)),'RPC-09'),
 ('101 quantity',jsonb_build_array(jsonb_build_object('product_id','99999999-9999-4999-8999-000000000001','quantity',101)),'RPC-08'),
 ('301 total',b||jsonb_build_array(jsonb_build_object('product_id','99999999-9999-4999-8999-000000000004','quantity',1)),'RPC-09'),
 ('oversize',jsonb_build_array(jsonb_build_object('product_id',repeat('x',16384),'quantity',1)),'RPC-09'),
 ('duplicate',jsonb_build_array(a->0,a->0),'RPC-09'),
 ('line overflow',jsonb_build_array(jsonb_build_object('product_id','99999999-9999-4999-8999-000000000032','quantity',2)),'RPC-11'),
 ('total overflow',jsonb_build_array(jsonb_build_object('product_id','99999999-9999-4999-8999-000000000032','quantity',1),jsonb_build_object('product_id','99999999-9999-4999-8999-000000000033','quantity',1)),'RPC-11')
 ) as x(label,items,err) loop
 perform set_config('role','service_role',true);
 begin
 perform public.create_inquiry('Fixture invalid','+56988880003',null,rec.items,null,null,null,gen_random_uuid());
 raise exception 'UNEXPECTED_SUCCESS %',rec.label;
 exception when sqlstate 'P0001' then if position(rec.err in sqlerrm)<>1 then raise; end if; end;
 perform set_config('role','postgres',true);
 end loop;
 if exists(select 1 from private.inquiry_phone_rate_limits where phone_canonical='56988880003') or exists(select 1 from public.orders where customer_phone='+56988880003') then raise exception 'invalid persisted'; end if;
 -- simulate 14 earlier successful events inside rolling 24h window, not last 10min
 insert into private.inquiry_phone_rate_limits(phone_canonical,created_at) select '56988880004',clock_timestamp()-interval '1 hour'*i from generate_series(1,14) i;
 v_items:=jsonb_build_array(a->0);
 perform set_config('role','service_role',true);
 r:=public.create_inquiry('Fixture daily','+56988880004',null,v_items,null,null,null,gen_random_uuid());
 if (r->>'success')::boolean is distinct from true then raise exception 'daily 15 failed'; end if;
 begin
 perform public.create_inquiry('Fixture daily','+56988880004',null,v_items,null,null,null,gen_random_uuid());
 raise exception 'UNEXPECTED_SUCCESS daily 16';
 exception when sqlstate 'P0001' then if position('RATE_LIMIT: límite de 15' in sqlerrm)<>1 then raise; end if; end;
 perform set_config('role','postgres',true);
 if (select count(*) from private.inquiry_phone_rate_limits where phone_canonical='56988880004')<>15 then raise exception 'daily quota count failed'; end if;
end $$;
select 'H09_EXTENDED_LIMITS_PASSED' as result;
rollback;

begin;
do $$
declare r text;
begin
foreach r in array array['anon','authenticated','service_role'] loop
 perform set_config('role',r,true);
 begin
  perform count(*) from public.orders;
  raise exception 'UNEXPECTED table access %',r;
 exception when insufficient_privilege then null; end;
 begin
  insert into public.orders(order_number,customer_name,customer_phone) values ('DENY-TEST','Test user','+56988880005');
  raise exception 'UNEXPECTED insert %',r;
 exception when insufficient_privilege then null; end;
 begin
  perform count(*) from private.inquiry_phone_rate_limits;
  raise exception 'UNEXPECTED quota table access %',r;
 exception when insufficient_privilege then null; end;
 if r <> 'service_role' then
 begin
  perform private.create_inquiry_internal('Test user','+56988880005',null,'[]'::jsonb,null,null,null,gen_random_uuid());
  raise exception 'UNEXPECTED private RPC %',r;
 exception when insufficient_privilege then null; end;
 begin
  perform public.create_inquiry('Test user','+56988880005',null,'[]'::jsonb,null,null,null,gen_random_uuid());
  raise exception 'UNEXPECTED public RPC %',r;
 exception when insufficient_privilege then null; end;
 end if;
 perform set_config('role','postgres',true);
end loop;
end $$;
select 'H09_ROLE_DENIALS_PASSED' as result;
rollback;
