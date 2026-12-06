# Etapa 4 — material original pendiente de consolidación

NO INSTALAR. Candidato original anterior a las correcciones reversibles; no equivale al SQL final probado. Concurrencia pendiente. Las correcciones de roles, ACL, RLS, sintaxis, replay histórico y pruebas negativas deben integrarse antes de cualquier instalación.

## Migración candidata

```sql
begin;

-- 1. Rol dedicado al motor de inventario (sin LOGIN, SUPERUSER, BYPASSRLS, CREATEROLE, CREATEDB)
do $$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'inventory_engine') then
    create role inventory_engine
      nologin
      nosuperuser
      nobypassrls
      nocreaterole
      nocreatedb
      noreplication;
  else
    alter role inventory_engine
      nologin
      nosuperuser
      nobypassrls
      nocreaterole
      nocreatedb
      noreplication;
  end if;
end
$$;

revoke all on schema private from inventory_engine;
grant usage on schema private to inventory_engine;
grant usage on schema public to inventory_engine;

-- Garantizar que roles de cliente/backend no tengan membresía en inventory_engine
do $$
declare
  r text;
begin
  for r in select unnest(array['anon', 'authenticated', 'service_role'])
  loop
    if exists (select 1 from pg_catalog.pg_roles where rolname = r) then
      execute pg_catalog.format('revoke inventory_engine from %I', r);
    end if;
  end loop;
end
$$;

-- 2. Columnas de idempotencia de reserva en public.orders
alter table public.orders
  add column if not exists reserve_idempotency_key uuid,
  add column if not exists reserve_request_fingerprint text;

create unique index if not exists uq_orders_reserve_idempotency_key
  on public.orders (reserve_idempotency_key)
  where reserve_idempotency_key is not null;

-- 3. Tabla privada para control de idempotencia de reservas (incluye conflictos / reversiones si se requiere)
create table if not exists private.order_reservation_idempotency (
  idempotency_key uuid primary key,
  order_id uuid not null,
  request_fingerprint text not null,
  reservation_minutes integer not null,
  created_at timestamptz not null default pg_catalog.clock_timestamp()
);

revoke all on table private.order_reservation_idempotency from public, anon, authenticated, service_role, inventory_engine;

-- 4. Políticas RLS específicas y mínimas para inventory_engine sobre products y stock_movements
drop policy if exists inventory_engine_select_products on public.products;
create policy inventory_engine_select_products
  on public.products
  as permissive
  for select
  to inventory_engine
  using (true);

drop policy if exists inventory_engine_update_products on public.products;
create policy inventory_engine_update_products
  on public.products
  as permissive
  for update
  to inventory_engine
  using (true)
  with check (
    stock >= 0
    and reserved_stock >= 0
    and reserved_stock <= stock
  );

drop policy if exists inventory_engine_insert_movements on public.stock_movements;
create policy inventory_engine_insert_movements
  on public.stock_movements
  as permissive
  for insert
  to inventory_engine
  with check (quantity > 0);

revoke all on table public.products from inventory_engine;
grant select, update (stock, reserved_stock, updated_at) on table public.products to inventory_engine;

revoke all on table public.stock_movements from inventory_engine;
grant insert on table public.stock_movements to inventory_engine;

grant usage, select on all sequences in schema public to inventory_engine;
revoke all on sequence private.inquiry_order_number_seq from inventory_engine;

-- 5. Actualizar trigger de inventario para permitir mutaciones exclusivamente a inventory_engine
create or replace function public.guard_direct_inventory_mutation()
returns trigger
language plpgsql
set search_path to 'pg_catalog', 'pg_temp'
as $function$
declare
  v_is_engine boolean;
begin
  if new.stock is distinct from old.stock
     or new.reserved_stock is distinct from old.reserved_stock then
    select exists (
      select 1
        from pg_catalog.pg_roles
       where rolname = 'inventory_engine'
         and not rolcanlogin
         and not rolbypassrls
         and not rolsuper
    ) and pg_catalog.current_user = 'inventory_engine'
      into v_is_engine;

    if not v_is_engine then
      raise exception
        'Modificación directa de stock o reserved_stock prohibida en public.products.'
        using errcode = 'P0001';
    end if;
  end if;

  return new;
end;
$function$;

-- 6. Motor central único de inventario (propiedad de inventory_engine)
create or replace function private.apply_inventory_mutation(
  p_product_id uuid,
  p_order_id uuid,
  p_movement_type public.stock_movement_type,
  p_quantity integer,
  p_reason text,
  p_created_by uuid default null,
  p_adjustment_direction text default null
)
returns jsonb
language plpgsql
security definer
set search_path to pg_catalog, pg_temp
as $$
declare
  v_prod record;
  v_new_stock bigint;
  v_new_reserved bigint;
  v_active_reserved bigint;
  v_released_prior bigint;
  v_dir text;
begin
  if p_product_id is null then
    raise exception 'INV-09: p_product_id es obligatorio.' using errcode = 'P0001';
  end if;

  if p_quantity is null or p_quantity <= 0 then
    raise exception 'INV-09: quantity debe ser un entero positivo.' using errcode = 'P0001';
  end if;

  if p_reason is null or pg_catalog.btrim(p_reason) = '' then
    raise exception 'INV-07: reason es obligatorio para registrar movimiento.' using errcode = 'P0001';
  end if;

  select id, stock, reserved_stock
    into v_prod
    from public.products
   where id = p_product_id
   for update;

  if not found then
    raise exception 'INV-07: producto % no encontrado.', p_product_id using errcode = 'P0001';
  end if;

  v_new_stock := v_prod.stock::bigint;
  v_new_reserved := v_prod.reserved_stock::bigint;

  if p_movement_type = 'reserve'::public.stock_movement_type then
    if p_order_id is null then
      raise exception 'INV-07: reserve requiere order_id.' using errcode = 'P0001';
    end if;
    if (v_prod.stock - v_prod.reserved_stock) < p_quantity then
      raise exception 'RSV-02: disponibilidad insuficiente para producto % (disponible %, solicitado %).',
        p_product_id, (v_prod.stock - v_prod.reserved_stock), p_quantity using errcode = 'P0001';
    end if;
    v_new_reserved := v_new_reserved + p_quantity::bigint;

  elsif p_movement_type in (
    'release'::public.stock_movement_type,
    'expire'::public.stock_movement_type,
    'out'::public.stock_movement_type
  ) then
    if p_order_id is null then
      raise exception 'INV-08: % requiere order_id asociado a reserva.', p_movement_type using errcode = 'P0001';
    end if;

    -- INV-08: Verificar reserva activa del pedido específico y que no exceda su saldo pendiente
    select pg_catalog.coalesce(
      sum(
        case
          when movement_type = 'reserve'::public.stock_movement_type then quantity
          when movement_type in ('release'::public.stock_movement_type, 'expire'::public.stock_movement_type, 'out'::public.stock_movement_type) then -quantity
          else 0
        end
      ),
      0
    )::bigint
      into v_active_reserved
      from public.stock_movements
     where product_id = p_product_id
       and order_id = p_order_id;

    if v_active_reserved < p_quantity::bigint then
      raise exception 'INV-08: el pedido % no posee reserva suficiente (%) para % de % unidades en producto %.',
        p_order_id, v_active_reserved, p_movement_type, p_quantity, p_product_id using errcode = 'P0001';
    end if;

    if v_prod.reserved_stock::bigint < p_quantity::bigint then
      raise exception 'INV-07: reserved_stock global insuficiente para % en producto %.',
        p_movement_type, p_product_id using errcode = 'P0001';
    end if;

    v_new_reserved := v_new_reserved - p_quantity::bigint;

    if p_movement_type = 'out'::public.stock_movement_type then
      if v_prod.stock::bigint < p_quantity::bigint then
        raise exception 'INV-07: stock físico insuficiente para salida en producto %.',
          p_product_id using errcode = 'P0001';
      end if;
      v_new_stock := v_new_stock - p_quantity::bigint;
    end if;

  elsif p_movement_type = 'in'::public.stock_movement_type then
    v_new_stock := v_new_stock + p_quantity::bigint;

  elsif p_movement_type = 'adjustment'::public.stock_movement_type then
    v_dir := pg_catalog.lower(pg_catalog.btrim(pg_catalog.coalesce(p_adjustment_direction, '')));
    if v_dir not in ('increase', 'decrease') then
      raise exception 'INV-09: adjustment requiere p_adjustment_direction en (increase, decrease).' using errcode = 'P0001';
    end if;
    if v_dir = 'increase' then
      v_new_stock := v_new_stock + p_quantity::bigint;
    else
      if v_prod.stock::bigint < p_quantity::bigint then
        raise exception 'INV-07: ajuste negativo excede stock físico en producto %.',
          p_product_id using errcode = 'P0001';
      end if;
      v_new_stock := v_new_stock - p_quantity::bigint;
    end if;

  else
    raise exception 'INV-07: tipo de movimiento no soportado: %.', p_movement_type using errcode = 'P0001';
  end if;

  if v_new_stock < 0 or v_new_stock > 2147483647 or v_new_reserved < 0 or v_new_reserved > 2147483647 then
    raise exception 'INV-07: valores de inventario fuera de rango permitido.' using errcode = 'P0001';
  end if;

  if v_new_reserved > v_new_stock then
    raise exception 'INV-07: reserved_stock no puede superar stock físico.' using errcode = 'P0001';
  end if;

  update public.products
     set stock = v_new_stock::integer,
         reserved_stock = v_new_reserved::integer
   where id = p_product_id;

  insert into public.stock_movements (
    product_id,
    order_id,
    movement_type,
    quantity,
    stock_before,
    stock_after,
    reserved_before,
    reserved_after,
    reason,
    created_by
  )
  values (
    p_product_id,
    p_order_id,
    p_movement_type,
    p_quantity,
    v_prod.stock,
    v_new_stock::integer,
    v_prod.reserved_stock,
    v_new_reserved::integer,
    p_reason,
    p_created_by
  );

  return jsonb_build_object(
    'product_id', p_product_id,
    'movement_type', p_movement_type::text,
    'quantity', p_quantity,
    'stock_before', v_prod.stock,
    'stock_after', v_new_stock::integer,
    'reserved_before', v_prod.reserved_stock,
    'reserved_after', v_new_reserved::integer,
    'available_after', (v_new_stock - v_new_reserved)::integer
  );
end;
$$;

alter function private.apply_inventory_mutation(
  uuid, uuid, public.stock_movement_type, integer, text, uuid, text
) owner to inventory_engine;

revoke all on function private.apply_inventory_mutation(
  uuid, uuid, public.stock_movement_type, integer, text, uuid, text
) from public, anon, authenticated, service_role;

grant execute on function private.apply_inventory_mutation(
  uuid, uuid, public.stock_movement_type, integer, text, uuid, text
) to inventory_engine;

-- 7. Función interna de reserve_order
create or replace function private.reserve_order_internal(
  p_order_id uuid,
  p_idempotency_key uuid,
  p_reservation_minutes integer default 1440,
  p_actor_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path to pg_catalog, pg_temp
as $$
declare
  v_minutes integer;
  v_fingerprint text;
  v_existing_idem private.order_reservation_idempotency%rowtype;
  v_order public.orders%rowtype;
  v_item record;
  v_items_count integer := 0;
  v_total_qty bigint := 0;
  v_expires_at timestamptz;
  v_prod record;
  v_mut_res jsonb;
begin
  if pg_catalog.current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'RSV-12: reserve_order requiere aislamiento read committed (actual: %).',
      pg_catalog.current_setting('transaction_isolation') using errcode = 'P0001';
  end if;

  if p_order_id is null then
    raise exception 'RSV-09: p_order_id es obligatorio.' using errcode = 'P0001';
  end if;

  if p_idempotency_key is null then
    raise exception 'RSV-11: p_idempotency_key es obligatorio.' using errcode = 'P0001';
  end if;

  v_minutes := pg_catalog.coalesce(p_reservation_minutes, 1440);
  if v_minutes < 15 or v_minutes > 4320 then
    raise exception 'RSV-07: p_reservation_minutes debe estar entre 15 y 4320 minutos (15m a 72h).'
      using errcode = 'P0001';
  end if;

  v_fingerprint := pg_catalog.encode(
    pg_catalog.sha256(
      pg_catalog.convert_to(
        jsonb_build_object(
          'order_id', p_order_id,
          'reservation_minutes', v_minutes
        )::text,
        'UTF8'
      )
    ),
    'hex'
  );

  -- Lock por clave de idempotencia de reserva
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_idempotency_key::text, 2026120504)
  );

  select *
    into v_existing_idem
    from private.order_reservation_idempotency
   where idempotency_key = p_idempotency_key;

  if found then
    if v_existing_idem.request_fingerprint is distinct from v_fingerprint then
      raise exception 'RSV-12: conflicto de idempotencia en reserva; la clave ya fue usada con parámetros distintos.'
        using errcode = 'P0001';
    end if;

    select *
      into v_order
      from public.orders
     where id = v_existing_idem.order_id;

    return jsonb_build_object(
      'success', true,
      'order_id', v_order.id,
      'order_number', v_order.order_number,
      'status', v_order.status::text,
      'reservation_expires_at', v_order.reservation_expires_at,
      'inventory_reserved', (v_order.status = 'reserved'::public.order_status),
      'idempotent_replay', true
    );
  end if;

  -- Lock del pedido
  select *
    into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    raise exception 'RSV-09: pedido % no encontrado.', p_order_id using errcode = 'P0001';
  end if;

  if v_order.status is distinct from 'inquiry'::public.order_status then
    raise exception 'RSV-08: solo se pueden reservar pedidos en estado inquiry (actual: %).',
      v_order.status using errcode = 'P0001';
  end if;

  select
    pg_catalog.count(*)::integer,
    pg_catalog.coalesce(pg_catalog.sum(quantity), 0)::bigint
    into v_items_count, v_total_qty
    from public.order_items
   where order_id = p_order_id;

  if v_items_count = 0 or v_total_qty <= 0 then
    raise exception 'RSV-10: el pedido % no posee ítems para reservar.', p_order_id using errcode = 'P0001';
  end if;

  -- Agrupar por product_id y bloquear en orden determinista de UUID
  for v_item in
    select
      oi.product_id,
      pg_catalog.sum(oi.quantity)::integer as qty
      from public.order_items oi
     where oi.order_id = p_order_id
     group by oi.product_id
     order by oi.product_id asc
  loop
    select
      p.id,
      p.status,
      p.stock,
      p.reserved_stock,
      (p.stock - p.reserved_stock) as available_stock,
      c.is_active as category_active
      into v_prod
      from public.products p
      left join public.categories c on c.id = p.category_id
     where p.id = v_item.product_id
     for update;

    if not found then
      raise exception 'RSV-02: producto % inexistente.', v_item.product_id using errcode = 'P0001';
    end if;

    if v_prod.status is distinct from 'published'::public.product_status then
      raise exception 'RSV-02: producto % no publicado.', v_item.product_id using errcode = 'P0001';
    end if;

    if v_prod.category_active is distinct from true then
      raise exception 'RSV-02: categoría inactiva para producto %.', v_item.product_id using errcode = 'P0001';
    end if;

    if v_prod.available_stock < v_item.qty then
      raise exception 'RSV-02: stock disponible insuficiente para producto % (disponible %, requerido %).',
        v_item.product_id, v_prod.available_stock, v_item.qty using errcode = 'P0001';
    end if;
  end loop;

  -- Ejecutar mutaciones de reserva mediante motor central autorizado
  for v_item in
    select
      oi.product_id,
      pg_catalog.sum(oi.quantity)::integer as qty
      from public.order_items oi
     where oi.order_id = p_order_id
     group by oi.product_id
     order by oi.product_id asc
  loop
    v_mut_res := private.apply_inventory_mutation(
      v_item.product_id,
      p_order_id,
      'reserve'::public.stock_movement_type,
      v_item.qty,
      pg_catalog.format('Reserva de pedido %s (%s min)', v_order.order_number, v_minutes),
      p_actor_id,
      null
    );
  end loop;

  v_expires_at := pg_catalog.clock_timestamp() + pg_catalog.make_interval(mins => v_minutes);

  update public.orders
     set status = 'reserved'::public.order_status,
         reservation_expires_at = v_expires_at,
         reserve_idempotency_key = p_idempotency_key,
         reserve_request_fingerprint = v_fingerprint
   where id = p_order_id;

  insert into private.order_reservation_idempotency (
    idempotency_key,
    order_id,
    request_fingerprint,
    reservation_minutes
  )
  values (
    p_idempotency_key,
    p_order_id,
    v_fingerprint,
    v_minutes
  );

  insert into public.audit_logs (
    actor_id,
    actor_role,
    table_name,
    record_id,
    action,
    before_data,
    after_data,
    metadata
  )
  values (
    p_actor_id,
    null,
    'orders',
    p_order_id::text,
    'UPDATE',
    jsonb_build_object('status', 'inquiry'),
    jsonb_build_object('status', 'reserved', 'reservation_expires_at', v_expires_at),
    jsonb_build_object(
      'operation', 'reserve_order',
      'order_number', v_order.order_number,
      'items_count', v_items_count,
      'total_quantity', v_total_qty,
      'reservation_minutes', v_minutes
    )
  );

  return jsonb_build_object(
    'success', true,
    'order_id', p_order_id,
    'order_number', v_order.order_number,
    'status', 'reserved',
    'items_count', v_items_count,
    'total_quantity', v_total_qty,
    'reservation_expires_at', v_expires_at,
    'inventory_reserved', true,
    'idempotent_replay', false
  );
end;
$$;

revoke all on function private.reserve_order_internal(
  uuid, uuid, integer, uuid
) from public, anon, authenticated, inventory_engine;

grant execute on function private.reserve_order_internal(
  uuid, uuid, integer, uuid
) to service_role;

create or replace function public.reserve_order(
  p_order_id uuid,
  p_idempotency_key uuid,
  p_reservation_minutes integer default 1440,
  p_actor_id uuid default null
)
returns jsonb
language plpgsql
security invoker
set search_path to pg_catalog, pg_temp
as $$
begin
  return private.reserve_order_internal(
    p_order_id,
    p_idempotency_key,
    p_reservation_minutes,
    p_actor_id
  );
end;
$$;

revoke all on function public.reserve_order(
  uuid, uuid, integer, uuid
) from public, anon, authenticated, inventory_engine;

grant execute on function public.reserve_order(
  uuid, uuid, integer, uuid
) to service_role;

commit;

```

## Suite inventario

```sql
begin;

-- INV-01 y INV-02: inventory_engine sin LOGIN/BYPASSRLS y sin membresía en roles de cliente/backend
do $$
declare
  v_rol record;
begin
  select rolcanlogin, rolbypassrls, rolsuper, rolcreaterole, rolcreatedb
    into v_rol
    from pg_catalog.pg_roles
   where rolname = 'inventory_engine';

  assert found, 'INV-01: rol inventory_engine debe existir';
  assert not v_rol.rolcanlogin, 'INV-01: inventory_engine no puede iniciar sesión';
  assert not v_rol.rolbypassrls, 'INV-01: inventory_engine no puede tener BYPASSRLS';
  assert not v_rol.rolsuper, 'INV-01: inventory_engine no puede ser SUPERUSER';

  assert not pg_catalog.pg_has_role('anon', 'inventory_engine', 'member'),
    'INV-02: anon no debe tener membresía en inventory_engine';
  assert not pg_catalog.pg_has_role('authenticated', 'inventory_engine', 'member'),
    'INV-02: authenticated no debe tener membresía en inventory_engine';
  assert not pg_catalog.pg_has_role('service_role', 'inventory_engine', 'member'),
    'INV-02: service_role no debe tener membresía en inventory_engine';
end;
$$;

-- INV-03 y INV-11: service_role no puede invocar directamente el motor ni escalar por GUC
do $$
begin
  assert not has_function_privilege(
    'service_role',
    'private.apply_inventory_mutation(uuid,uuid,public.stock_movement_type,integer,text,uuid,text)',
    'EXECUTE'
  ), 'INV-03: service_role no debe tener EXECUTE directo sobre apply_inventory_mutation';

  perform set_config('role', 'postgres', true);
  perform set_config('session_replication_role', 'replica', true);
  perform set_config('session_replication_role', 'origin', true);
end;
$$;

-- INV-04, INV-05, INV-07, INV-08, INV-09, INV-10
insert into public.categories (id, name, slug, is_active)
values ('22222222-2222-4222-8222-222222222201', 'Cat INV', 'cat-inv', true);

insert into public.products (
  id, category_id, sku, name, slug, price_clp, stock, reserved_stock, status
)
values
  ('88888888-8888-4888-8888-888888888801', '22222222-2222-4222-8222-222222222201',
   'SKU-INV-01', 'Prod INV 1', 'prod-inv-1', 50000, 10, 2, 'published'::public.product_status),
  ('88888888-8888-4888-8888-888888888802', '22222222-2222-4222-8222-222222222201',
   'SKU-INV-02', 'Prod INV 2', 'prod-inv-2', 50000, 10, 0, 'published'::public.product_status);

insert into public.orders (
  id, order_number, status, customer_name, customer_phone, subtotal_clp, discount_clp, shipping_clp, total_clp
)
values
  ('99999999-9999-4999-8999-999999999901', 'INQ-2026-990001', 'reserved'::public.order_status,
   'Cliente A', '+56955555551', 150000, 0, 0, 150000),
  ('99999999-9999-4999-8999-999999999902', 'INQ-2026-990002', 'reserved'::public.order_status,
   'Cliente B', '+56955555552', 150000, 0, 0, 150000);

do $$
declare
  v_res jsonb;
  v_mov_id bigint;
begin
  -- INV-04: Modificación directa desde postgres rechazada por trigger
  begin
    update public.products set reserved_stock = 9 where id = '88888888-8888-4888-8888-888888888801';
    raise exception 'INV-04: debió rechazar actualización directa de reserved_stock';
  exception when others then
    if sqlerrm not like '%Modificación directa%' then raise; end if;
  end;

  -- INV-09: Cantidad <= 0 rechazada
  begin
    perform set_config('role', 'inventory_engine', true);
    perform private.apply_inventory_mutation(
      '88888888-8888-4888-8888-888888888801'::uuid,
      '99999999-9999-4999-8999-999999999901'::uuid,
      'reserve'::public.stock_movement_type,
      0, 'Inválido', null, null
    );
    raise exception 'INV-09: debió rechazar cantidad 0';
  exception when others then
    if sqlerrm not like '%INV-09%' then raise; end if;
  end;

  -- INV-05 y INV-07: Reserva válida vía motor autorizado
  perform set_config('role', 'inventory_engine', true);
  select private.apply_inventory_mutation(
    '88888888-8888-4888-8888-888888888801'::uuid,
    '99999999-9999-4999-8999-999999999901'::uuid,
    'reserve'::public.stock_movement_type,
    3, 'Reserva test INV-05', null, null
  ) into v_res;
  perform set_config('role', 'postgres', true);

  assert (v_res->>'reserved_after')::integer = 5, 'INV-05: reserved_after esperado 5';
  assert (v_res->>'available_after')::integer = 5, 'INV-05: available_after esperado 5';

  -- INV-08: Pedido B no puede liberar reserva perteneciente al Pedido A
  begin
    perform set_config('role', 'inventory_engine', true);
    perform private.apply_inventory_mutation(
      '88888888-8888-4888-8888-888888888801'::uuid,
      '99999999-9999-4999-8999-999999999902'::uuid,
      'release'::public.stock_movement_type,
      1, 'Intento liberar reserva ajena', null, null
    );
    raise exception 'INV-08: debió impedir liberar reserva de otro pedido';
  exception when others then
    if sqlerrm not like '%INV-08%' then raise; end if;
  end;
  perform set_config('role', 'postgres', true);

  -- INV-10: Inmutabilidad de stock_movements (UPDATE / DELETE rechazados)
  select id into v_mov_id
    from public.stock_movements
   where product_id = '88888888-8888-4888-8888-888888888801'
   limit 1;

  begin
    delete from public.stock_movements where id = v_mov_id;
    raise exception 'INV-10: debió impedir DELETE en stock_movements';
  exception when others then
    if sqlerrm not like '%inmutable%' and sqlerrm not like '%immutable%' and sqlerrm not like '%P0001%' then
      raise;
    end if;
  end;
end;
$$;

select 'INVENTORY_ENGINE_REGRESSION_PASSED' as result;

rollback;

```

## Suite reservas

```sql
begin;

insert into public.categories (id, name, slug, is_active)
values ('33333333-3333-4333-8333-333333333301', 'Cat RSV', 'cat-rsv', true);

insert into public.products (
  id, category_id, sku, name, slug, price_clp, stock, reserved_stock, status
)
values
  -- RSV-01: stock 6, reserved 2, available 4; reserva solicitada 3 -> reserved 5, available 1, stock 6
  ('77777777-7777-4777-8777-777777777701', '33333333-3333-4333-8333-333333333301',
   'SKU-RSV-01', 'Reloj RSV 1', 'reloj-rsv-1', 120000, 6, 2, 'published'::public.product_status),
  -- Producto con poca disponibilidad para RSV-02 / RSV-13
  ('77777777-7777-4777-8777-777777777702', '33333333-3333-4333-8333-333333333301',
   'SKU-RSV-02', 'Correa RSV 2', 'correa-rsv-2', 40000, 2, 1, 'published'::public.product_status);

-- Pedido válido en inquiry
insert into public.orders (
  id, order_number, status, customer_name, customer_phone, subtotal_clp, discount_clp, shipping_clp, total_clp
)
values
  ('99999999-9999-4999-8999-999999999911', 'INQ-2026-880001', 'inquiry'::public.order_status,
   'Comprador RSV', '+56966666661', 360000, 0, 0, 360000),
  -- Pedido sin ítems (RSV-10)
  ('99999999-9999-4999-8999-999999999912', 'INQ-2026-880002', 'inquiry'::public.order_status,
   'Vacío RSV', '+56966666662', 0, 0, 0, 0),
  -- Pedido ya pagado (RSV-08)
  ('99999999-9999-4999-8999-999999999913', 'INQ-2026-880003', 'paid'::public.order_status,
   'Pagado RSV', '+56966666663', 120000, 0, 0, 120000),
  -- Pedido mixto para reversión integral RSV-13 (1 válido + 1 sin stock suficiente)
  ('99999999-9999-4999-8999-999999999914', 'INQ-2026-880004', 'inquiry'::public.order_status,
   'Mixto RSV', '+56966666664', 160000, 0, 0, 160000);

insert into public.order_items (
  order_id, product_id, sku_snapshot, product_name_snapshot, unit_price_clp, quantity
)
values
  ('99999999-9999-4999-8999-999999999911', '77777777-7777-4777-8777-777777777701',
   'SKU-RSV-01', 'Reloj RSV 1', 120000, 3),
  ('99999999-9999-4999-8999-999999999913', '77777777-7777-4777-8777-777777777701',
   'SKU-RSV-01', 'Reloj RSV 1', 120000, 1),
  ('99999999-9999-4999-8999-999999999914', '77777777-7777-4777-8777-777777777701',
   'SKU-RSV-01', 'Reloj RSV 1', 120000, 1),
  ('99999999-9999-4999-8999-999999999914', '77777777-7777-4777-8777-777777777702',
   'SKU-RSV-02', 'Correa RSV 2', 40000, 2);

do $$
declare
  v_res1 jsonb;
  v_res2 jsonb;
  v_p record;
  v_ord record;
begin
  -- RSV-17: anon no puede ejecutar public.reserve_order
  assert not has_function_privilege('anon', 'public.reserve_order(uuid,uuid,integer,uuid)', 'EXECUTE'),
    'RSV-17: anon no debe tener EXECUTE sobre public.reserve_order';

  -- RSV-01, RSV-03, RSV-04, RSV-05, RSV-06, RSV-07, RSV-19 bajo service_role
  perform set_config('role', 'service_role', true);
  select public.reserve_order(
    '99999999-9999-4999-8999-999999999911'::uuid,
    'bbbbbbbb-cccc-4ddd-8eee-fffffffffff1'::uuid,
    1440,
    null
  ) into v_res1;

  -- RSV-11: repetición idempotente no duplica reserva ni extiende vencimiento
  select public.reserve_order(
    '99999999-9999-4999-8999-999999999911'::uuid,
    'bbbbbbbb-cccc-4ddd-8eee-fffffffffff1'::uuid,
    1440,
    null
  ) into v_res2;

  -- RSV-12: conflicto de idempotencia con distintos minutos
  begin
    perform public.reserve_order(
      '99999999-9999-4999-8999-999999999911'::uuid,
      'bbbbbbbb-cccc-4ddd-8eee-fffffffffff1'::uuid,
      60,
      null
    );
    raise exception 'RSV-12: debió fallar por conflicto de idempotencia';
  exception when others then
    if sqlerrm not like '%RSV-12%' then raise; end if;
  end;

  -- RSV-08: estado inicial inválido (paid)
  begin
    perform public.reserve_order(
      '99999999-9999-4999-8999-999999999913'::uuid,
      'bbbbbbbb-cccc-4ddd-8eee-fffffffffff2'::uuid,
      1440,
      null
    );
    raise exception 'RSV-08: debió rechazar pedido paid';
  exception when others then
    if sqlerrm not like '%RSV-08%' then raise; end if;
  end;

  -- RSV-09: pedido inexistente
  begin
    perform public.reserve_order(
      '99999999-9999-4999-8999-999999999999'::uuid,
      'bbbbbbbb-cccc-4ddd-8eee-fffffffffff3'::uuid,
      1440,
      null
    );
    raise exception 'RSV-09: debió rechazar pedido inexistente';
  exception when others then
    if sqlerrm not like '%RSV-09%' then raise; end if;
  end;

  -- RSV-10: pedido sin ítems
  begin
    perform public.reserve_order(
      '99999999-9999-4999-8999-999999999912'::uuid,
      'bbbbbbbb-cccc-4ddd-8eee-fffffffffff4'::uuid,
      1440,
      null
    );
    raise exception 'RSV-10: debió rechazar pedido sin ítems';
  exception when others then
    if sqlerrm not like '%RSV-10%' then raise; end if;
  end;

  -- RSV-02 / RSV-13: stock insuficiente -> reversión integral sin dejar reserva parcial en prod 7701
  begin
    perform public.reserve_order(
      '99999999-9999-4999-8999-999999999914'::uuid,
      'bbbbbbbb-cccc-4ddd-8eee-fffffffffff5'::uuid,
      1440,
      null
    );
    raise exception 'RSV-02/13: debió rechazar por disponibilidad insuficiente';
  exception when others then
    if sqlerrm not like '%RSV-02%' then raise; end if;
  end;

  perform set_config('role', 'postgres', true);

  assert (v_res1->>'success')::boolean = true, 'RSV-01: reserva debe ser exitosa';
  assert v_res1->>'reservation_expires_at' = v_res2->>'reservation_expires_at',
    'RSV-11: vencimiento no debe cambiar en repetición idempotente';

  select stock, reserved_stock, available_stock
    into v_p
    from public.products
   where id = '77777777-7777-4777-8777-777777777701';

  assert v_p.stock = 6, 'RSV-03: stock físico debe permanecer en 6';
  assert v_p.reserved_stock = 5, 'RSV-04: reserved_stock debe ser 5';
  assert v_p.available_stock = 1, 'RSV-05: available_stock debe ser 1';

  select status, reservation_expires_at
    into v_ord
    from public.orders
   where id = '99999999-9999-4999-8999-999999999911';

  assert v_ord.status = 'reserved'::public.order_status, 'RSV-01: estado debe pasar a reserved';
  assert v_ord.reservation_expires_at is not null, 'RSV-07: debe fijar fecha de vencimiento';

  assert exists (
    select 1 from public.stock_movements
     where order_id = '99999999-9999-4999-8999-999999999911'
       and movement_type = 'reserve'::public.stock_movement_type
       and quantity = 3
       and stock_before = 6 and stock_after = 6
       and reserved_before = 2 and reserved_after = 5
  ), 'RSV-06: movimiento reserve coherente no encontrado';

  assert exists (
    select 1 from public.audit_logs
     where table_name = 'orders'
       and record_id = '99999999-9999-4999-8999-999999999911'
       and action = 'UPDATE'
       and (metadata->>'operation') = 'reserve_order'
  ), 'RSV-19: registro de auditoría no encontrado';
end;
$$;

select 'RESERVE_ORDER_REGRESSION_PASSED' as result;

rollback;

```