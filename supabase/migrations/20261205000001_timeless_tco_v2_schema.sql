-- ============================================================================
-- TIMELESS TCO V2 - Etapa 01/02: Esquema Relacional Base (12 Tablas)
-- Migración: 20261205000001_timeless_tco_v2_schema.sql
-- ============================================================================

begin;

create or replace function public.max_clp_amount()
returns bigint
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select 9000000000000000::bigint;
$$;
revoke all on function public.max_clp_amount() from public, anon, authenticated;

-- 1. TIPOS ENUMERADOS
create type public.product_status as enum ('draft', 'published', 'archived');
create type public.admin_role as enum ('super_admin', 'admin', 'editor');
create type public.order_status as enum (
  'inquiry',
  'pending',
  'reserved',
  'paid',
  'fulfilled',
  'cancelled',
  'expired'
);
create type public.stock_movement_type as enum (
  'in',
  'out',
  'adjustment',
  'reserve',
  'release',
  'expire'
);

-- 2. FUNCIONES AUXILIARES BASE
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;
revoke all on function public.set_updated_at() from public, anon, authenticated;

create or replace function public.prevent_mutation()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  raise exception 'Operación % no permitida en %.% por política de inmutabilidad.',
    tg_op, tg_table_schema, tg_table_name;
end;
$$;
revoke all on function public.prevent_mutation() from public, anon, authenticated;

create or replace function public.normalize_phone(p_phone text)
returns text
language plpgsql
immutable
set search_path = pg_catalog, pg_temp
as $$
declare
  v_clean text;
begin
  if p_phone is null then
    return null;
  end if;
  v_clean := regexp_replace(trim(p_phone), '[\s\-\(\)]', '', 'g');
  if v_clean !~ '^\+?[0-9]{7,15}$' then
    raise exception 'Formato de teléfono inválido: %', p_phone;
  end if;
  return v_clean;
end;
$$;
revoke all on function public.normalize_phone(text) from public, anon, authenticated;

create or replace function public.normalize_email(p_email text)
returns text
language plpgsql
immutable
set search_path = pg_catalog, pg_temp
as $$
declare
  v_clean text;
begin
  if p_email is null then
    return null;
  end if;
  v_clean := lower(trim(p_email));
  if v_clean !~ '^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$' then
    raise exception 'Formato de correo electrónico inválido: %', p_email;
  end if;
  return v_clean;
end;
$$;
revoke all on function public.normalize_email(text) from public, anon, authenticated;

-- ============================================================================
-- MÓDULO 1: CATÁLOGO (5 TABLAS)
-- ============================================================================

-- 1.1 categories (BD-01: exige READ COMMITTED para snapshot fresco tras lock)
create table public.categories (
  id uuid primary key default gen_random_uuid(),
  parent_id uuid references public.categories(id) on delete set null,
  name text not null check (char_length(trim(name)) >= 2),
  slug text not null unique check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'),
  description text,
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_categories_not_self_parent check (parent_id is null or parent_id <> id)
);

create or replace function public.check_category_hierarchy_cycle()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_cycle boolean;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'La modificación de jerarquías en categories requiere nivel de aislamiento read committed (actual: %).',
      current_setting('transaction_isolation');
  end if;

  perform pg_advisory_xact_lock(20261205, 1);

  if new.parent_id is null then
    return new;
  end if;

  with recursive ancestors(id) as (
    select new.parent_id
    union
    select c.parent_id
      from public.categories c
      join ancestors a on c.id = a.id
     where c.parent_id is not null
  )
  select exists(select 1 from ancestors where id = new.id)
    into v_cycle;

  if v_cycle then
    raise exception 'Referencia circular detectada en public.categories para id %.', new.id;
  end if;

  return new;
end;
$$;
revoke all on function public.check_category_hierarchy_cycle() from public, anon, authenticated;

create index idx_categories_parent_id on public.categories(parent_id);
create index idx_categories_active_order on public.categories(is_active, sort_order);

create trigger trg_categories_check_cycle
  before insert or update of parent_id on public.categories
  for each row execute function public.check_category_hierarchy_cycle();

create trigger trg_categories_updated_at
  before update on public.categories
  for each row execute function public.set_updated_at();

-- 1.2 products (BD-08, BD-09 con chk_products_price_clp_check explícito)
create table public.products (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories(id) on delete restrict,
  sku text not null unique check (char_length(trim(sku)) >= 2),
  name text not null check (char_length(trim(name)) >= 2),
  slug text not null unique check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'),
  description text,
  price_clp bigint not null,
  sale_price_clp bigint,
  stock integer not null default 0 check (stock >= 0),
  reserved_stock integer not null default 0 check (reserved_stock >= 0),
  available_stock integer generated always as (stock - reserved_stock) stored,
  color text,
  material text,
  dimensions text,
  status public.product_status not null default 'draft',
  is_featured boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_products_price_clp_check check (price_clp >= 0 and price_clp <= public.max_clp_amount()),
  constraint chk_products_sale_price_clp_check check (
    sale_price_clp is null
    or (sale_price_clp >= 0 and sale_price_clp < price_clp and sale_price_clp <= public.max_clp_amount())
  ),
  constraint chk_products_reserved_lte_stock check (reserved_stock <= stock),
  constraint chk_products_available_nonneg check ((stock - reserved_stock) >= 0)
);

create or replace function public.guard_direct_inventory_mutation()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if new.stock is distinct from old.stock or new.reserved_stock is distinct from old.reserved_stock then
    raise exception 'Modificación directa de stock o reserved_stock prohibida en public.products.';
  end if;
  return new;
end;
$$;
revoke all on function public.guard_direct_inventory_mutation() from public, anon, authenticated;

create index idx_products_category_id on public.products(category_id);
create index idx_products_status on public.products(status);
create index idx_products_featured on public.products(is_featured) where status = 'published';
create index idx_products_published_featured_created
  on public.products(is_featured desc, created_at desc)
  where status = 'published';

create trigger trg_products_guard_inventory
  before update on public.products
  for each row execute function public.guard_direct_inventory_mutation();

create trigger trg_products_updated_at
  before update on public.products
  for each row execute function public.set_updated_at();

-- 1.3 product_images
create table public.product_images (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  storage_path text not null unique,
  alt_text text not null default '',
  width integer not null default 896 check (width = 896),
  height integer not null default 1200 check (height = 1200),
  sort_order integer not null default 0,
  is_primary boolean not null default false,
  created_at timestamptz not null default now()
);

create index idx_product_images_product_order on public.product_images(product_id, sort_order);

create unique index uq_product_images_one_primary_per_product
  on public.product_images(product_id)
  where is_primary = true;

-- 1.4 collections
create table public.collections (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) >= 2),
  slug text not null unique check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'),
  description text,
  banner_storage_path text,
  starts_at timestamptz,
  ends_at timestamptz,
  is_active boolean not null default true,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at is null or starts_at is null or ends_at > starts_at)
);

create index idx_collections_active_order on public.collections(is_active, sort_order, created_at desc);

create trigger trg_collections_updated_at
  before update on public.collections
  for each row execute function public.set_updated_at();

-- 1.5 collection_products
create table public.collection_products (
  collection_id uuid not null references public.collections(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  primary key (collection_id, product_id)
);

create index idx_collection_products_product_id on public.collection_products(product_id);

-- ============================================================================
-- MÓDULO 2: ADMINISTRACIÓN (4 TABLAS)
-- ============================================================================

-- 2.1 profiles
create table public.profiles (
  id uuid primary key references auth.users(id) on delete restrict,
  email text not null unique,
  full_name text not null check (char_length(trim(full_name)) >= 2),
  role public.admin_role not null default 'editor',
  is_active boolean not null default true,
  mfa_enforced boolean not null default true check (mfa_enforced = true),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.normalize_profile_fields()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  new.email := public.normalize_email(new.email);
  return new;
end;
$$;
revoke all on function public.normalize_profile_fields() from public, anon, authenticated;

create or replace function public.enforce_profile_mfa_invariant()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if new.mfa_enforced is distinct from true then
    raise exception 'mfa_enforced no puede desactivarse en public.profiles.';
  end if;
  new.mfa_enforced := true;
  return new;
end;
$$;
revoke all on function public.enforce_profile_mfa_invariant() from public, anon, authenticated;

create trigger trg_profiles_normalize
  before insert or update on public.profiles
  for each row execute function public.normalize_profile_fields();

create trigger trg_profiles_enforce_mfa
  before insert or update on public.profiles
  for each row execute function public.enforce_profile_mfa_invariant();

create trigger trg_profiles_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();

-- 2.2 site_settings
create table public.site_settings (
  id integer primary key default 1 check (id = 1),
  brand_name text not null default 'TIMELESS TCO',
  logo_storage_path text,
  butterfly_asset_path text,
  hero_image_path text,
  hero_title text not null default 'Detalles que reflejan tu esencia',
  hero_subtitle text not null default 'Siluetas estructuradas y acabados nobles pensados para acompañar cada momento.',
  hero_cta_label text not null default 'Explorar colección',
  hero_cta_url text not null default '#catalogo' check (hero_cta_url = '#catalogo'),
  hero_text_position text not null default 'center-left'
    check (hero_text_position in ('top-left', 'top-center', 'center-left', 'center', 'bottom-left', 'bottom-center')),
  hero_text_color text not null default '#181512' check (hero_text_color ~ '^#[0-9A-Fa-f]{6}$'),
  hero_overlay_color text not null default '#FAF8F5' check (hero_overlay_color ~ '^#[0-9A-Fa-f]{6}$'),
  hero_overlay_opacity numeric(3,2) not null default 0.55 check (hero_overlay_opacity >= 0 and hero_overlay_opacity <= 1),
  primary_color text not null default '#181512' check (primary_color ~ '^#[0-9A-Fa-f]{6}$'),
  accent_color text not null default '#B89B5E' check (accent_color ~ '^#[0-9A-Fa-f]{6}$'),
  whatsapp_number text,
  whatsapp_default_message text,
  instagram_url text,
  tiktok_url text,
  contact_email text,
  business_hours text,
  shipping_notice text,
  updated_by uuid references public.profiles(id) on delete restrict,
  updated_at timestamptz not null default now(),
  constraint chk_site_settings_instagram_url check (
    instagram_url is null
    or instagram_url ~* '^https://(www\.)?instagram\.com/[A-Za-z0-9._]+/?$'
  ),
  constraint chk_site_settings_tiktok_url check (
    tiktok_url is null
    or tiktok_url ~* '^https://(www\.)?tiktok\.com/@[A-Za-z0-9._]+/?$'
  )
);

create or replace function public.normalize_site_settings()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if new.whatsapp_number is not null and btrim(new.whatsapp_number) <> '' then
    new.whatsapp_number := public.normalize_phone(new.whatsapp_number);
  else
    new.whatsapp_number := null;
  end if;

  if new.contact_email is not null and btrim(new.contact_email) <> '' then
    new.contact_email := public.normalize_email(new.contact_email);
  else
    new.contact_email := null;
  end if;

  if new.instagram_url is not null and btrim(new.instagram_url) = '' then
    new.instagram_url := null;
  end if;

  if new.tiktok_url is not null and btrim(new.tiktok_url) = '' then
    new.tiktok_url := null;
  end if;

  return new;
end;
$$;
revoke all on function public.normalize_site_settings() from public, anon, authenticated;

create trigger trg_site_settings_normalize
  before insert or update on public.site_settings
  for each row execute function public.normalize_site_settings();

create trigger trg_site_settings_updated_at
  before update on public.site_settings
  for each row execute function public.set_updated_at();

-- 2.3 audit_logs
create table public.audit_logs (
  id bigint generated always as identity primary key,
  actor_id uuid references public.profiles(id) on delete restrict,
  actor_role public.admin_role,
  table_name text not null,
  record_id text not null,
  action text not null check (action in ('INSERT', 'UPDATE', 'DELETE', 'STOCK_OP', 'SECURITY')),
  before_data jsonb,
  after_data jsonb,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index idx_audit_logs_table_record on public.audit_logs(table_name, record_id);
create index idx_audit_logs_actor_created on public.audit_logs(actor_id, created_at desc);

create trigger trg_audit_logs_immutable
  before update or delete on public.audit_logs
  for each row execute function public.prevent_mutation();

-- 2.4 legal_documents
create table public.legal_documents (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug in ('terms', 'privacy', 'exchanges-returns')),
  title text not null,
  content_md text not null default '',
  version integer not null default 1 check (version >= 1),
  is_published boolean not null default false,
  approved_by uuid references public.profiles(id) on delete restrict,
  approved_at timestamptz,
  updated_by uuid references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_legal_docs_approval_consistency check (
    (is_published = false and approved_by is null and approved_at is null)
    or (is_published = true and approved_by is not null and approved_at is not null)
  )
);

create or replace function public.invalidate_legal_approval_on_edit()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if tg_op = 'UPDATE' and (
    new.content_md is distinct from old.content_md
    or new.title is distinct from old.title
  ) then
    new.is_published := false;
    new.approved_by := null;
    new.approved_at := null;
    if new.version <= old.version then
      new.version := old.version + 1;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.invalidate_legal_approval_on_edit() from public, anon, authenticated;

create or replace function public.guard_legal_document_publication()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if new.is_published or new.approved_by is not null or new.approved_at is not null then
    raise exception 'Publicación legal deshabilitada en etapa base.';
  end if;
  return new;
end;
$$;
revoke all on function public.guard_legal_document_publication() from public, anon, authenticated;

create trigger trg_legal_documents_invalidate_edit
  before update on public.legal_documents
  for each row execute function public.invalidate_legal_approval_on_edit();

create trigger trg_legal_documents_guard_publish
  before insert or update on public.legal_documents
  for each row execute function public.guard_legal_document_publication();

create trigger trg_legal_documents_updated_at
  before update on public.legal_documents
  for each row execute function public.set_updated_at();

-- ============================================================================
-- MÓDULO 3: GESTIÓN COMERCIAL (3 TABLAS)
-- ============================================================================

-- 3.1 orders
create table public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique,
  status public.order_status not null default 'inquiry',
  customer_name text not null check (char_length(trim(customer_name)) >= 2),
  customer_email text,
  customer_phone text not null,
  shipping_region text,
  shipping_commune text,
  shipping_address text,
  customer_notes text,
  internal_notes text,
  reservation_expires_at timestamptz,
  subtotal_clp bigint not null default 0 check (subtotal_clp >= 0 and subtotal_clp <= public.max_clp_amount()),
  discount_clp bigint not null default 0 check (discount_clp >= 0 and discount_clp <= public.max_clp_amount()),
  shipping_clp bigint not null default 0 check (shipping_clp >= 0 and shipping_clp <= public.max_clp_amount()),
  total_clp bigint not null default 0 check (total_clp >= 0 and total_clp <= public.max_clp_amount()),
  managed_by uuid references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_orders_totals check (
    discount_clp <= subtotal_clp
    and total_clp = subtotal_clp - discount_clp + shipping_clp
    and total_clp <= public.max_clp_amount()
  ),
  constraint chk_orders_reservation_expiry check (
    status <> 'reserved' or reservation_expires_at is not null
  )
);

create or replace function public.normalize_order_contact()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  new.customer_phone := public.normalize_phone(new.customer_phone);
  if new.customer_email is not null and btrim(new.customer_email) <> '' then
    new.customer_email := public.normalize_email(new.customer_email);
  else
    new.customer_email := null;
  end if;
  return new;
end;
$$;
revoke all on function public.normalize_order_contact() from public, anon, authenticated;

create index idx_orders_status_created on public.orders(status, created_at desc);
create index idx_orders_reservation_expiry on public.orders(reservation_expires_at) where status = 'reserved';
create index idx_orders_customer_phone on public.orders(customer_phone);

create trigger trg_orders_normalize_contact
  before insert or update on public.orders
  for each row execute function public.normalize_order_contact();

create trigger trg_orders_updated_at
  before update on public.orders
  for each row execute function public.set_updated_at();

-- 3.2 order_items (BD-02 con bloqueo FOR UPDATE sobre orders)
create or replace function public.compute_order_item_subtotal(
  p_unit_price_clp bigint,
  p_quantity integer
)
returns bigint
language plpgsql
immutable
set search_path = pg_catalog, pg_temp
as $$
declare
  v_max_clp constant numeric := public.max_clp_amount()::numeric;
  v_prod numeric;
begin
  if p_unit_price_clp < 0 or p_quantity < 1 then
    raise exception 'Valores inválidos en ítem de pedido: precio %, cantidad %.', p_unit_price_clp, p_quantity;
  end if;

  v_prod := p_unit_price_clp::numeric * p_quantity::numeric;
  if v_prod > v_max_clp then
    raise exception 'Subtotal de ítem excede el límite monetario máximo permitido.';
  end if;

  return v_prod::bigint;
end;
$$;
revoke all on function public.compute_order_item_subtotal(bigint, integer) from public, anon, authenticated;

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  product_id uuid not null references public.products(id) on delete restrict,
  sku_snapshot text not null,
  product_name_snapshot text not null,
  unit_price_clp bigint not null check (unit_price_clp >= 0 and unit_price_clp <= public.max_clp_amount()),
  quantity integer not null check (quantity >= 1),
  subtotal_clp bigint generated always as (
    public.compute_order_item_subtotal(unit_price_clp, quantity)
  ) stored,
  created_at timestamptz not null default now()
);

create or replace function public.guard_order_items_integrity()
returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
declare
  v_target_order_id uuid;
  v_order_status public.order_status;
begin
  v_target_order_id := case when tg_op = 'DELETE' then old.order_id else new.order_id end;

  select status
    into v_order_status
    from public.orders
   where id = v_target_order_id
     for update;

  if v_order_status is null then
    raise exception 'Pedido % no encontrado.', v_target_order_id;
  end if;

  if tg_op = 'INSERT' then
    if v_order_status <> 'inquiry' then
      raise exception 'Solo se pueden insertar ítems en pedidos en estado inquiry (actual: %).', v_order_status;
    end if;
    return new;
  end if;

  if tg_op = 'UPDATE' then
    if new.order_id is distinct from old.order_id then
      raise exception 'No se permite trasladar ítems entre pedidos.';
    end if;

    if v_order_status <> 'inquiry' then
      raise exception 'No se pueden modificar ítems de un pedido en estado %.', v_order_status;
    end if;

    return new;
  end if;

  if tg_op = 'DELETE' then
    if v_order_status <> 'inquiry' then
      raise exception 'No se pueden eliminar ítems de un pedido en estado %.', v_order_status;
    end if;
    return old;
  end if;

  return null;
end;
$$;
revoke all on function public.guard_order_items_integrity() from public, anon, authenticated;

create index idx_order_items_order_id on public.order_items(order_id);
create index idx_order_items_product_id on public.order_items(product_id);

create trigger trg_order_items_guard
  before insert or update or delete on public.order_items
  for each row execute function public.guard_order_items_integrity();

-- 3.3 stock_movements
create table public.stock_movements (
  id bigint generated always as identity primary key,
  product_id uuid not null references public.products(id) on delete restrict,
  order_id uuid references public.orders(id) on delete restrict,
  movement_type public.stock_movement_type not null,
  quantity integer not null check (quantity > 0),
  stock_before integer not null check (stock_before >= 0),
  stock_after integer not null check (stock_after >= 0),
  reserved_before integer not null check (reserved_before >= 0),
  reserved_after integer not null check (reserved_after >= 0),
  reason text not null check (char_length(trim(reason)) >= 3),
  created_by uuid references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint chk_stock_movements_before check (reserved_before <= stock_before),
  constraint chk_stock_movements_available_after check ((stock_after - reserved_after) >= 0),
  constraint chk_stock_movements_reserved_lte_stock check (reserved_after <= stock_after)
);

create index idx_stock_movements_product_created on public.stock_movements(product_id, created_at desc);
create index idx_stock_movements_order_id on public.stock_movements(order_id);

create trigger trg_stock_movements_immutable
  before update or delete on public.stock_movements
  for each row execute function public.prevent_mutation();

-- ============================================================================
-- SEGURIDAD BASE ETAPA 1: RLS ACTIVO Y DENEGACIÓN EXPLÍCITA DE PRIVILEGIOS
-- ============================================================================
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.product_images enable row level security;
alter table public.collections enable row level security;
alter table public.collection_products enable row level security;
alter table public.profiles enable row level security;
alter table public.site_settings enable row level security;
alter table public.audit_logs enable row level security;
alter table public.legal_documents enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.stock_movements enable row level security;

revoke all privileges on table
  public.categories, public.products, public.product_images, public.collections,
  public.collection_products, public.profiles, public.site_settings, public.audit_logs,
  public.legal_documents, public.orders, public.order_items, public.stock_movements
from public, anon, authenticated;

revoke all privileges on sequence
  public.audit_logs_id_seq, public.stock_movements_id_seq
from public, anon, authenticated;

insert into public.site_settings (id) values (1);

do $$
declare
  n integer;
begin
  select count(*) into n
  from pg_catalog.pg_class c
  join pg_catalog.pg_namespace ns on ns.oid = c.relnamespace
  where ns.nspname = 'public'
    and c.relkind = 'r'
    and c.relrowsecurity
    and c.relname in (
      'categories', 'products', 'product_images', 'collections',
      'collection_products', 'profiles', 'site_settings', 'audit_logs',
      'legal_documents', 'orders', 'order_items', 'stock_movements'
    );
  if n <> 12 then
    raise exception 'Se esperaban 12 tablas con RLS, encontradas %.', n;
  end if;
end;
$$;

commit;