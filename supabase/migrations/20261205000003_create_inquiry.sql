begin;

create schema if not exists private;
revoke all on schema private from public, anon, authenticated, service_role;
grant usage on schema private to service_role;

alter table public.orders
  add column if not exists idempotency_key uuid,
  add column if not exists request_fingerprint text;

create unique index if not exists uq_orders_idempotency_key
  on public.orders (idempotency_key)
  where idempotency_key is not null;

create sequence if not exists private.inquiry_order_number_seq
  as bigint
  increment by 1
  minvalue 1
  no maxvalue
  cache 1;

revoke all on sequence private.inquiry_order_number_seq from public, anon, authenticated, service_role;

create table if not exists private.inquiry_phone_rate_limits (
  phone_canonical text not null,
  created_at timestamptz not null default pg_catalog.clock_timestamp()
);

create index if not exists idx_inquiry_phone_rate_limits_phone_time
  on private.inquiry_phone_rate_limits (phone_canonical, created_at desc);

alter table private.inquiry_phone_rate_limits enable row level security;
revoke all on table private.inquiry_phone_rate_limits from public, anon, authenticated, service_role;

create or replace function private.canonical_phone_key(p_phone text)
returns text
language plpgsql
immutable
set search_path to pg_catalog, pg_temp
as $$
declare
  v_norm text;
begin
  v_norm := public.normalize_phone(p_phone);
  if v_norm is null then
    return null;
  end if;
  return pg_catalog.ltrim(v_norm, '+');
end;
$$;

create or replace function private.next_inquiry_order_number()
returns text
language plpgsql
volatile
set search_path to pg_catalog, pg_temp
as $$
declare
  v_seq bigint;
  v_year text;
  v_padded text;
begin
  v_seq := pg_catalog.nextval('private.inquiry_order_number_seq'::regclass);
  v_year := pg_catalog.to_char(
    pg_catalog.timezone('America/Santiago', pg_catalog.clock_timestamp()),
    'YYYY'
  );
  v_padded := pg_catalog.lpad(
    v_seq::text,
    greatest(6, pg_catalog.char_length(v_seq::text)),
    '0'
  );
  return pg_catalog.format('INQ-%s-%s', v_year, v_padded);
end;
$$;

create or replace function private.create_inquiry_internal(
  p_customer_name text,
  p_customer_phone text,
  p_customer_email text,
  p_items jsonb,
  p_customer_notes text,
  p_shipping_region text,
  p_shipping_commune text,
  p_idempotency_key uuid
)
returns jsonb
language plpgsql
security definer
set search_path to pg_catalog, pg_temp
as $$
declare
  v_name text;
  v_phone text;
  v_phone_key text;
  v_email text;
  v_notes text;
  v_region text;
  v_commune text;
  v_items_text text;
  v_raw_item jsonb;
  v_key text;
  v_prod_id_text text;
  v_product_id uuid;
  v_qty_text text;
  v_qty integer;
  v_seen_ids uuid[] := '{}'::uuid[];
  v_raw_ids uuid[] := '{}'::uuid[];
  v_raw_qtys integer[] := '{}'::integer[];
  v_items_count integer := 0;
  v_total_qty bigint := 0;
  v_subtotal_num numeric := 0;
  v_subtotal_clp bigint;
  v_max_clp numeric;
  v_fingerprint text;
  v_existing public.orders%rowtype;
  v_cnt_10m integer;
  v_cnt_24h integer;
  v_order_number text;
  v_order_id uuid;
  v_idx integer;
  v_prod record;
  v_unit_price bigint;
  v_line_subtotal numeric;
  v_resolved_items jsonb := '[]'::jsonb;
  v_canonical_request jsonb;
  v_sorted_items jsonb;
begin
  if current_setting('transaction_isolation') <> 'read committed' then raise exception 'RPC-12: requiere read committed'; end if;
  v_max_clp := public.max_clp_amount()::numeric;

  -- RPC-01: Nombre válido y longitud limitada (2..120)
  if p_customer_name is null then
    raise exception 'RPC-01: p_customer_name es obligatorio.' using errcode = 'P0001';
  end if;
  v_name := pg_catalog.btrim(p_customer_name);
  if pg_catalog.char_length(v_name) < 2 or pg_catalog.char_length(v_name) > 120 then
    raise exception 'RPC-01: p_customer_name debe tener entre 2 y 120 caracteres.' using errcode = 'P0001';
  end if;

  -- RPC-02: Teléfono válido y normalizado
  if p_customer_phone is null or pg_catalog.btrim(p_customer_phone) = '' then
    raise exception 'RPC-02: p_customer_phone es obligatorio.' using errcode = 'P0001';
  end if;
  v_phone := public.normalize_phone(p_customer_phone);
  v_phone_key := private.canonical_phone_key(p_customer_phone);
  if v_phone is null or v_phone_key is null then
    raise exception 'RPC-02: p_customer_phone no es válido.' using errcode = 'P0001';
  end if;

  -- RPC-03: Correo válido cuando sea informado (<= 254)
  if p_customer_email is not null and pg_catalog.btrim(p_customer_email) <> '' then
    if pg_catalog.char_length(pg_catalog.btrim(p_customer_email)) > 254 then
      raise exception 'RPC-03: p_customer_email excede 254 caracteres.' using errcode = 'P0001';
    end if;
    v_email := public.normalize_email(p_customer_email);
    if v_email is null then
      raise exception 'RPC-03: p_customer_email no es válido.' using errcode = 'P0001';
    end if;
  else
    v_email := null;
  end if;

  -- Límites opcionales de texto
  if p_customer_notes is not null then
    v_notes := p_customer_notes;
    if pg_catalog.char_length(v_notes) > 1000 then
      raise exception 'RPC-09: p_customer_notes excede 1000 caracteres.' using errcode = 'P0001';
    end if;
  else
    v_notes := null;
  end if;

  if p_shipping_region is not null and pg_catalog.btrim(p_shipping_region) <> '' then
    v_region := pg_catalog.btrim(p_shipping_region);
    if pg_catalog.char_length(v_region) > 80 then
      raise exception 'RPC-09: p_shipping_region excede 80 caracteres.' using errcode = 'P0001';
    end if;
  else
    v_region := null;
  end if;

  if p_shipping_commune is not null and pg_catalog.btrim(p_shipping_commune) <> '' then
    v_commune := pg_catalog.btrim(p_shipping_commune);
    if pg_catalog.char_length(v_commune) > 80 then
      raise exception 'RPC-09: p_shipping_commune excede 80 caracteres.' using errcode = 'P0001';
    end if;
  else
    v_commune := null;
  end if;

  -- Idempotencia obligatoria
  if p_idempotency_key is null then
    raise exception 'RPC-12: p_idempotency_key es obligatorio.' using errcode = 'P0001';
  end if;

  -- RPC-04 y RPC-09: Carrito no vacío y tamaño JSON <= 16 KiB
  if p_items is null
     or jsonb_typeof(p_items) <> 'array' then
    raise exception 'RPC-04: p_items debe ser un arreglo JSON no vacío.' using errcode = 'P0001';
  end if;

  if jsonb_array_length(p_items) = 0 then raise exception 'RPC-04: carrito vacío'; end if;
  v_items_text := p_items::text;
  if pg_catalog.octet_length(v_items_text) > 16384 then
    raise exception 'RPC-09: p_items excede el tamaño máximo de 16 KiB.' using errcode = 'P0001';
  end if;

  if jsonb_array_length(p_items) > 30 then
    raise exception 'RPC-09: p_items excede el máximo de 30 productos distintos.' using errcode = 'P0001';
  end if;

  for v_raw_item in select value from jsonb_array_elements(p_items)
  loop
    if v_raw_item is null or jsonb_typeof(v_raw_item) <> 'object' then
      raise exception 'RPC-05: cada elemento de p_items debe ser un objeto JSON.' using errcode = 'P0001';
    end if;

    for v_key in select jsonb_object_keys(v_raw_item)
    loop
      if v_key not in ('product_id', 'quantity') then
        raise exception 'RPC-09: campo no permitido en ítem: %.', v_key using errcode = 'P0001';
      end if;
    end loop;

    if not (v_raw_item ? 'product_id') or not (v_raw_item ? 'quantity') then
      raise exception 'RPC-05: cada ítem requiere product_id y quantity.' using errcode = 'P0001';
    end if;

    if jsonb_typeof(v_raw_item->'product_id') <> 'string' then
      raise exception 'RPC-05: product_id debe ser texto UUID válido.' using errcode = 'P0001';
    end if;

    v_prod_id_text := v_raw_item->>'product_id';
    begin
      v_product_id := v_prod_id_text::uuid;
    exception when invalid_text_representation then
      raise exception 'RPC-05: product_id inválido: %.', v_prod_id_text using errcode = 'P0001';
    end;

    -- RPC-08: Cantidad entera positiva (1..100)
    if jsonb_typeof(v_raw_item->'quantity') <> 'number' then
      raise exception 'RPC-08: quantity debe ser un número entero.' using errcode = 'P0001';
    end if;

    v_qty_text := v_raw_item->>'quantity';
    if v_qty_text !~ '^[0-9]+$' then
      raise exception 'RPC-08: quantity debe ser un entero positivo.' using errcode = 'P0001';
    end if;

    if length(v_qty_text) > 3 then raise exception 'RPC-08: quantity fuera de rango'; end if;
    v_qty := v_qty_text::integer;
    if v_qty < 1 or v_qty > 100 then
      raise exception 'RPC-08: quantity debe estar entre 1 y 100.' using errcode = 'P0001';
    end if;

    v_total_qty := v_total_qty + v_qty;
    if v_total_qty > 300 then
      raise exception 'RPC-09: cantidad total por consulta excede 300 unidades.' using errcode = 'P0001';
    end if;

    if v_product_id = any(v_seen_ids) then
      raise exception 'RPC-09: producto duplicado en p_items: %.', v_product_id using errcode = 'P0001';
    end if;

    v_seen_ids := pg_catalog.array_append(v_seen_ids, v_product_id);
    v_raw_ids := pg_catalog.array_append(v_raw_ids, v_product_id);
    v_raw_qtys := pg_catalog.array_append(v_raw_qtys, v_qty);
  end loop;

  v_items_count := coalesce(pg_catalog.array_length(v_raw_ids, 1), 0);

  select coalesce(
    jsonb_agg(
      jsonb_build_object('product_id', x.pid, 'quantity', x.qty)
      order by x.pid
    ),
    '[]'::jsonb
  )
  into v_sorted_items
  from unnest(v_raw_ids, v_raw_qtys) as x(pid, qty);

  v_canonical_request := jsonb_build_object(
    'customer_name', v_name,
    'customer_phone', v_phone_key,
    'customer_email', coalesce(v_email, ''),
    'customer_notes', coalesce(v_notes, ''),
    'shipping_region', coalesce(v_region, ''),
    'shipping_commune', coalesce(v_commune, ''),
    'items', v_sorted_items
  );

  v_fingerprint := pg_catalog.encode(
    pg_catalog.sha256(
      pg_catalog.convert_to(v_canonical_request::text, 'UTF8')
    ),
    'hex'
  );

  -- Bloqueo de idempotencia previo a lectura/inserción para evitar duplicados concurrentes
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_idempotency_key::text, 2026120501)
  );

  select *
    into v_existing
    from public.orders
   where idempotency_key = p_idempotency_key
   for update;

  if found then
    if v_existing.request_fingerprint is distinct from v_fingerprint then
      raise exception 'RPC-12: conflicto de idempotencia; la clave ya fue usada con datos distintos.'
        using errcode = 'P0001';
    end if;

    return jsonb_build_object(
      'success', true,
      'order_id', v_existing.id,
      'order_number', v_existing.order_number,
      'status', v_existing.status,
      'items_count', (
        select pg_catalog.count(*)::integer from public.order_items where order_id = v_existing.id
      ),
      'total_quantity', (
        select coalesce(pg_catalog.sum(quantity), 0)::bigint
          from public.order_items
         where order_id = v_existing.id
      ),
      'subtotal_clp', v_existing.subtotal_clp,
      'total_clp', v_existing.total_clp,
      'shipping_pending', true,
      'inventory_reserved', false,
      'availability_confirmed', false,
      'idempotent_replay', true
    );
  end if;

  -- Cuota anti-abuso por teléfono canónico (3/10m, 15/24h)
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_phone_key, 2026120502)
  );

  delete from private.inquiry_phone_rate_limits
   where phone_canonical = v_phone_key
     and created_at < pg_catalog.clock_timestamp() - interval '24 hours';

  select
    pg_catalog.count(*) filter (
      where created_at >= pg_catalog.clock_timestamp() - interval '10 minutes'
    )::integer,
    pg_catalog.count(*)::integer
    into v_cnt_10m, v_cnt_24h
    from private.inquiry_phone_rate_limits
   where phone_canonical = v_phone_key;

  if v_cnt_10m >= 3 then
    raise exception 'RATE_LIMIT: límite de 3 consultas nuevas cada 10 minutos alcanzado.'
      using errcode = 'P0001';
  end if;

  if v_cnt_24h >= 15 then
    raise exception 'RATE_LIMIT: límite de 15 consultas nuevas cada 24 horas alcanzado.'
      using errcode = 'P0001';
  end if;

  -- RPC-06, RPC-07, RPC-10, RPC-11: Validar productos y resolver un único snapshot de precios
  for v_idx in 1..v_items_count
  loop
    v_product_id := v_raw_ids[v_idx];
    v_qty := v_raw_qtys[v_idx];

    select
      p.id,
      p.sku,
      p.name,
      p.price_clp,
      p.sale_price_clp,
      p.status,
      c.is_active as category_active
      into v_prod
      from public.products p
      left join public.categories c on c.id = p.category_id
     where p.id = v_product_id;

    if not found or v_prod.sku is null then
      raise exception 'RPC-06: producto inexistente: %.', v_product_id using errcode = 'P0001';
    end if;

    if v_prod.status is distinct from 'published'::public.product_status then
      raise exception 'RPC-06: producto no publicado: %.', v_product_id using errcode = 'P0001';
    end if;

    if v_prod.category_active is distinct from true then
      raise exception 'RPC-07: categoría inactiva para producto %.', v_product_id using errcode = 'P0001';
    end if;

    v_unit_price := coalesce(v_prod.sale_price_clp, v_prod.price_clp);
    if v_unit_price is null or v_unit_price < 0 then
      raise exception 'RPC-10: precio inválido en producto %.', v_product_id using errcode = 'P0001';
    end if;

    v_line_subtotal := v_unit_price::numeric * v_qty::numeric;
    if v_line_subtotal > v_max_clp then
      raise exception 'RPC-11: subtotal de ítem excede límite monetario.' using errcode = 'P0001';
    end if;

    v_subtotal_num := v_subtotal_num + v_line_subtotal;
    if v_subtotal_num > v_max_clp then
      raise exception 'RPC-11: total de consulta excede límite monetario.' using errcode = 'P0001';
    end if;

    v_resolved_items := v_resolved_items || jsonb_build_array(
      jsonb_build_object(
        'product_id', v_prod.id,
        'sku', v_prod.sku,
        'name', v_prod.name,
        'unit_price_clp', v_unit_price,
        'quantity', v_qty
      )
    );
  end loop;

  v_subtotal_clp := v_subtotal_num::bigint;
  v_order_number := private.next_inquiry_order_number();

  insert into public.orders (
    order_number,
    status,
    customer_name,
    customer_email,
    customer_phone,
    shipping_region,
    shipping_commune,
    shipping_address,
    customer_notes,
    internal_notes,
    reservation_expires_at,
    subtotal_clp,
    discount_clp,
    shipping_clp,
    total_clp,
    managed_by,
    idempotency_key,
    request_fingerprint
  )
  values (
    v_order_number,
    'inquiry'::public.order_status,
    v_name,
    v_email,
    v_phone,
    v_region,
    v_commune,
    null,
    v_notes,
    null,
    null,
    v_subtotal_clp,
    0,
    0,
    v_subtotal_clp,
    null,
    p_idempotency_key,
    v_fingerprint
  )
  returning id into v_order_id;

  -- Inserta snapshots idénticos a los utilizados en el cálculo del total
  insert into public.order_items (
    order_id,
    product_id,
    sku_snapshot,
    product_name_snapshot,
    unit_price_clp,
    quantity
  )
  select
    v_order_id,
    (elem->>'product_id')::uuid,
    elem->>'sku',
    elem->>'name',
    (elem->>'unit_price_clp')::bigint,
    (elem->>'quantity')::integer
  from jsonb_array_elements(v_resolved_items) as elem;

  insert into private.inquiry_phone_rate_limits (phone_canonical, created_at)
  values (v_phone_key, pg_catalog.clock_timestamp());

  -- RPC-15: Auditoría sin duplicar datos personales sensibles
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
    null,
    null,
    'orders',
    v_order_id::text,
    'INSERT',
    null,
    null,
    jsonb_build_object(
      'operation', 'create_inquiry',
      'source', 'storefront',
      'items_count', v_items_count,
      'total_quantity', v_total_qty,
      'inventory_changed', false
    )
  );

  return jsonb_build_object(
    'success', true,
    'order_id', v_order_id,
    'order_number', v_order_number,
    'status', 'inquiry',
    'items_count', v_items_count,
    'total_quantity', v_total_qty,
    'subtotal_clp', v_subtotal_clp,
    'total_clp', v_subtotal_clp,
    'shipping_pending', true,
    'inventory_reserved', false,
    'availability_confirmed', false
  );
end;
$$;

revoke all on function private.create_inquiry_internal(
  text, text, text, jsonb, text, text, text, uuid
) from public, anon, authenticated;

grant execute on function private.create_inquiry_internal(
  text, text, text, jsonb, text, text, text, uuid
) to service_role;

create or replace function public.create_inquiry(
  p_customer_name text,
  p_customer_phone text,
  p_customer_email text default null,
  p_items jsonb default '[]'::jsonb,
  p_customer_notes text default null,
  p_shipping_region text default null,
  p_shipping_commune text default null,
  p_idempotency_key uuid default null
)
returns jsonb
language plpgsql
security invoker
set search_path to pg_catalog, pg_temp
as $$
begin
  return private.create_inquiry_internal(
    p_customer_name,
    p_customer_phone,
    p_customer_email,
    p_items,
    p_customer_notes,
    p_shipping_region,
    p_shipping_commune,
    p_idempotency_key
  );
end;
$$;

revoke all on function public.create_inquiry(
  text, text, text, jsonb, text, text, text, uuid
) from public, anon, authenticated;

grant execute on function public.create_inquiry(
  text, text, text, jsonb, text, text, text, uuid
) to service_role;

revoke all on function private.canonical_phone_key(text), private.next_inquiry_order_number() from public, anon, authenticated, service_role;
commit;
