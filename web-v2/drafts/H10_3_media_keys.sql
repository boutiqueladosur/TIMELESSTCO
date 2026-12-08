-- H10.3 barrier prototype, NOT a migration. PostgreSQL disposable fixture only.
-- Requires migrations 01-03 and committed test-only H10.2 draft.
-- H10.2 phase gate is unchanged. No DELETING/DELETED transition, external
-- Storage call, cleanup child or production service grants are enabled.
begin;
create table private.media_keys(
 bucket_id text not null default 'catalog-media' check(bucket_id='catalog-media'),
 storage_path text not null,
 product_id uuid not null,
 gate text not null default 'OPEN' check(gate in ('OPEN','CLOSED')),
 gate_version bigint not null default 0 check(gate_version>=0),
 closed_at timestamptz,
 cleanup_after timestamptz,
 -- Fixture evidence ONLY; never trusted as actual remote writer drain.
 simulated_drain_at timestamptz,
 created_at timestamptz not null default clock_timestamp(),
 updated_at timestamptz not null default clock_timestamp(),
 primary key(bucket_id,storage_path),
 check(storage_path ~ ('^products/'||product_id::text||'/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$')),
 check((gate='OPEN' and closed_at is null and cleanup_after is null and simulated_drain_at is null)
    or (gate='CLOSED' and closed_at is not null and cleanup_after is not null
     and cleanup_after>=closed_at+interval '24 hours'
     and (simulated_drain_at is null or cleanup_after>=simulated_drain_at+interval '24 hours')))
);
alter table private.media_keys enable row level security;
revoke all on private.media_keys from public,anon,authenticated,service_role,
 timeless_h102_executor,timeless_h102_request,timeless_h102_worker;

create function private.h103_guard_key() returns trigger
language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
begin
 if tg_op<>'UPDATE' then
  raise exception using errcode='PZ012',message='Media key tombstone cannot be removed';
 end if;
 if (new.bucket_id,new.storage_path,new.product_id,new.created_at)
    is distinct from (old.bucket_id,old.storage_path,old.product_id,old.created_at)
    or new.gate_version<>old.gate_version+1
    or (old.gate='CLOSED' and (new.gate<>'CLOSED' or new.closed_at is distinct from old.closed_at
      or new.cleanup_after<old.cleanup_after
      or (old.simulated_drain_at is not null and
        (new.simulated_drain_at is null or new.simulated_drain_at<old.simulated_drain_at)))) then
  raise exception using errcode='PZ012',message='Immutable or closed media key';
 end if;
 return new;
end $$;
create trigger h103_guard_key before update or delete on private.media_keys
 for each row execute function private.h103_guard_key();
create trigger h103_no_truncate before truncate on private.media_keys
 for each statement execute function private.h103_guard_key();

-- Initial prototype deliberately owner-only, fail closed for application roles.
-- No SECURITY DEFINER exposed; eventual bounded H11 entrypoints still required.
-- Each new link writes the gate row, serializing against retirement.
-- Path changes and cascades must retire old key via the same protocol; this
-- prototype rejects them until the old gate has been closed.
create function private.h103_guard_image() returns trigger
language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare k private.media_keys;
begin
 if current_setting('transaction_isolation')<>'read committed' then
  raise exception using errcode='PZ012',message='Unsupported media isolation';
 end if;
 if tg_op='UPDATE' and (new.product_id,new.storage_path) is not distinct from (old.product_id,old.storage_path) then
  return new;
 end if;
 if tg_op in ('UPDATE','DELETE') then
  select * into k from private.media_keys where bucket_id='catalog-media' and storage_path=old.storage_path for update;
  if not found or k.gate<>'CLOSED' then
   raise exception using errcode='PZ012',message='Retire old media key first';
  end if;
 end if;
 if tg_op='DELETE' then return old;end if;
 update private.media_keys set gate_version=gate_version+1,updated_at=clock_timestamp()
 where bucket_id='catalog-media' and storage_path=new.storage_path and product_id=new.product_id and gate='OPEN';
 if not found then raise exception using errcode='PZ012',message='Untracked or closed media key';end if;
 return new;
end $$;
create trigger h103_image_link_guard before insert or update of storage_path,product_id on public.product_images
 for each row execute function private.h103_guard_image();
create trigger h103_image_unlink_guard before delete on public.product_images
 for each row execute function private.h103_guard_image();

-- Simulated cutover in fixture transaction only. Direct authenticated catalog
-- link/unlink/replace and cascade via products are disabled; real cutover/H11
-- must supply authorized replacement paths. Service_role bypass and actual
-- Storage API behavior remain H12/H13 verification gates.
revoke insert,update,delete,truncate on public.product_images from public,anon,authenticated,service_role;
revoke delete,truncate on public.products from public,anon,authenticated,service_role;
-- Restrictive policies protect even if a permissive policy is later added.
create policy h103_no_direct_catalog_upload on storage.objects as restrictive for insert to public
 with check(bucket_id<>'catalog-media');
create policy h103_no_direct_catalog_remove on storage.objects as restrictive for delete to public
 using(bucket_id<>'catalog-media');
create policy h103_no_direct_catalog_update on storage.objects as restrictive for update to public
 using(bucket_id<>'catalog-media') with check(bucket_id<>'catalog-media');

-- Fixture-only retirement. No physical deletion, no external I/O.
-- p_image null means close an already unreferenced key; otherwise delete only
-- the exact expected catalog reference within the same transaction.
create function private.h103_retire(p_path text,p_image uuid)
returns private.media_keys language plpgsql security invoker
set search_path=pg_catalog,pg_temp as $$
declare k private.media_keys; t timestamptz; n integer;
begin
 if current_setting('transaction_isolation')<>'read committed' then
  raise exception using errcode='PZ012',message='Unsupported media isolation';end if;
 select * into k from private.media_keys where bucket_id='catalog-media' and storage_path=p_path for update;
 if not found or k.gate<>'OPEN' then raise exception using errcode='PZ012',message='Key not open';end if;
 t:=clock_timestamp();
 if p_image is null then
  if exists(select 1 from public.product_images where storage_path=p_path) then
   raise exception using errcode='PZ012',message='Referenced key';end if;
 else
  if not exists(select 1 from public.product_images where id=p_image and storage_path=p_path and product_id=k.product_id) then
   raise exception using errcode='PZ012',message='Stale retirement reference';end if;
 end if;
 update private.media_keys set gate='CLOSED',gate_version=gate_version+1,closed_at=t,
  cleanup_after=t+interval '24 hours',updated_at=t
 where bucket_id='catalog-media' and storage_path=p_path returning * into k;
 if p_image is not null then
  delete from public.product_images where id=p_image and storage_path=p_path and product_id=k.product_id;
  get diagnostics n=row_count;
  if n<>1 then raise exception using errcode='PZ012',message='Stale retirement reference';end if;
 end if;
 if exists(select 1 from public.product_images where storage_path=p_path) then
  raise exception using errcode='PZ012',message='Referenced key';end if;
 return k;
end $$;

-- Strictly read-only evaluation: never returns an authorization or deletion token.
-- Snapshot-only decision, not a permit. Checks all references irrespective of visibility.
-- In production, actual transition must use same key lock + fresh checks and
-- verified external writer drain. Here remote proof is deliberately simulated.
create function private.h103_dry_run(p_path text)
returns text language plpgsql security invoker
set search_path=pg_catalog,pg_temp as $$
declare k private.media_keys; t timestamptz:=clock_timestamp();
begin
 select * into k from private.media_keys where bucket_id='catalog-media' and storage_path=p_path;
 if not found then return 'BLOCKED_UNKNOWN_KEY';end if;
 if exists(select 1 from public.product_images where storage_path=p_path) then return 'BLOCKED_REFERENCE';end if;
 if k.gate<>'CLOSED' then return 'BLOCKED_OPEN_GATE';end if;
 if k.cleanup_after>t then return 'BLOCKED_GRACE';end if;
 if exists(select 1 from private.media_operations
  where (target_path=p_path or previous_path=p_path)
   and (status in ('PENDING','VALIDATED','UPLOADED','REVIEW_REQUIRED') or lease_expires_at>t))
 then return 'BLOCKED_WRITER';end if;
 if k.simulated_drain_at is null then return 'BLOCKED_DRAIN_UNKNOWN';end if;
 return 'ELIGIBLE_SIMULATION_ONLY';
end $$;

revoke all on function private.h103_guard_key(),private.h103_guard_image(),
 private.h103_retire(text,uuid),private.h103_dry_run(text)
 from public,anon,authenticated,service_role,timeless_h102_executor,timeless_h102_request,timeless_h102_worker;
-- No grant of any H10.3 entrypoint to application roles.
-- No production import/backfill, cleanup child/events, writer admission or actual
-- DELETING/DELETED state yet. All are explicit promotion gates.
rollback;
