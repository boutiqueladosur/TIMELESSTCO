-- DRAFT ONLY. Review and test in disposable PostgreSQL/Supabase first.
-- Not an executable deployment instruction. Depends on migrations 01-03.
-- This phase cannot validate, upload, link, unlink or physically delete media.
begin;
create type private.media_operation_kind as enum ('add','replace','unlink','cleanup');
create type private.media_operation_state as enum
 ('PENDING','VALIDATED','UPLOADED','LINKED','UNLINKED','REVIEW_REQUIRED',
  'REJECTED','RETIRED','QUARANTINED','DELETING','DELETED','RETAINED');
create type private.media_validation_source as enum ('none','client','server');

create table private.media_operations (
 id uuid primary key default pg_catalog.gen_random_uuid(),
 principal_key text not null check (length(principal_key) between 1 and 120),
 actor_id uuid not null,
 idempotency_key uuid not null check (idempotency_key <> '00000000-0000-0000-0000-000000000000'),
 request_hash text not null check (request_hash ~ '^[0-9a-f]{64}$'),
 operation_type private.media_operation_kind not null,
 status private.media_operation_state not null default 'PENDING',
 product_id uuid not null,
 image_id uuid,
 target_path text not null,
 previous_path text,
 parent_operation_id uuid references private.media_operations(id) on delete restrict,
 requested_sha256 text check (requested_sha256 ~ '^[0-9a-f]{64}$'),
 requested_mime text check (requested_mime in ('image/jpeg','image/png','image/webp')),
 requested_alt text check (char_length(requested_alt)<=500),
 requested_sort_order integer check (requested_sort_order>=0),
 validation_source private.media_validation_source not null default 'none',
 validator_version text,
 validated_by text,
 validated_at timestamptz,
 content_sha256 text check (content_sha256 ~ '^[0-9a-f]{64}$'),
 mime_type text check (mime_type in ('image/jpeg','image/png','image/webp')),
 size_bytes integer check (size_bytes between 1 and 2097152),
 width integer check (width=896),
 height integer check (height=1200),
 attempt_count integer not null default 0 check (attempt_count>=0),
 lease_owner uuid,
 lease_expires_at timestamptz,
 lease_version bigint not null default 0 check (lease_version>=0),
 state_version bigint not null default 0 check (state_version>=0),
 cleanup_after timestamptz,
 next_retry_at timestamptz not null default now(),
 last_error_code text check (last_error_code ~ '^[A-Z0-9_]{1,64}$'),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 completed_at timestamptz,
 unique(principal_key,idempotency_key),
 check ((lease_owner is null)=(lease_expires_at is null)),
 check (parent_operation_id is null or parent_operation_id<>id),
 check (target_path ~ ('^products/'||product_id::text||
   '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$')),
 check (previous_path is null or previous_path ~ ('^products/'||product_id::text||
   '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$')),
 check (case operation_type
  when 'add' then image_id is not null and previous_path is null and parent_operation_id is null
    and requested_sha256 is not null and requested_mime is not null and requested_alt is not null and requested_sort_order is not null
  when 'replace' then image_id is not null and previous_path is not null and previous_path<>target_path and parent_operation_id is null
    and requested_sha256 is not null and requested_mime is not null and requested_alt is null and requested_sort_order is null
  when 'unlink' then image_id is not null and previous_path is null and parent_operation_id is null
    and requested_sha256 is null and requested_mime is null and requested_alt is null and requested_sort_order is null
  when 'cleanup' then previous_path is null and requested_sha256 is null and requested_mime is null and requested_alt is null and requested_sort_order is null
  else false end),
 check (operation_type not in ('add','replace') or target_path ~
   '/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}[.](jpg|png|webp)$'),
 check (validation_source<>'server' or (validator_version is not null and validated_by is not null and validated_at is not null
   and content_sha256 is not null and mime_type is not null and size_bytes is not null and width is not null and height is not null)),
 -- Hard phase gate: future states require explicit reviewed migration.
 constraint h102_phase_gate check (operation_type in ('add','replace','unlink') and status in ('PENDING','REVIEW_REQUIRED')
    and validation_source='none' and validator_version is null and validated_by is null and validated_at is null
    and content_sha256 is null and mime_type is null and size_bytes is null and width is null and height is null
    and cleanup_after is null and completed_at is null and (status='PENDING' or lease_owner is null))
);
create unique index media_new_key_uq on private.media_operations(target_path) where operation_type in ('add','replace');
create unique index media_cleanup_key_uq on private.media_operations(target_path) where operation_type='cleanup';
create index media_work_idx on private.media_operations(next_retry_at,id) where status='PENDING' and lease_owner is null;
create index media_grace_idx on private.media_operations(cleanup_after,id) where status='QUARANTINED';
create index media_lease_idx on private.media_operations(lease_expires_at,id) where lease_owner is not null;
create index media_product_idx on private.media_operations(product_id,created_at);
create index media_parent_idx on private.media_operations(parent_operation_id);
alter table private.media_operations enable row level security;
revoke all on private.media_operations from public,anon,authenticated,service_role;
revoke all on type private.media_operation_kind,private.media_operation_state,private.media_validation_source from public,anon,authenticated,service_role;

-- H10.2 intent guard. Only explicitly enumerated operational fields may mutate.
-- Validation fields remain immutable during this phase.
create function private.media_guard_intent() returns trigger
 language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare mutable_fields text[]:=array['status','attempt_count','lease_owner','lease_expires_at',
 'lease_version','state_version','next_retry_at','last_error_code','updated_at'];
begin
 if tg_op<>'UPDATE' then
  raise exception using errcode='PZ011',message='Media intent cannot be removed';
 end if;
 if (to_jsonb(new)-mutable_fields) is distinct from (to_jsonb(old)-mutable_fields) then
  raise exception using errcode='PZ011',message='Immutable media intent';
 end if;
 if old.status='REVIEW_REQUIRED' then
  raise exception using errcode='PZ011',message='Uncertain intent is frozen';
 end if;
 if new.state_version<>old.state_version+1 or new.lease_version<old.lease_version
    or new.attempt_count<old.attempt_count then
  raise exception using errcode='PZ011',message='Invalid operational version';
 end if;
 return new;
end $$;
create trigger media_intent_guard before update or delete on private.media_operations
 for each row execute function private.media_guard_intent();
create trigger media_intent_no_truncate before truncate on private.media_operations
 for each statement execute function private.media_guard_intent();

-- Separate immutable private event ledger. public.audit_logs stays untouched.
-- Trigger stays invoker; constrained executor receives INSERT only below.
create table private.media_operation_events (
 id bigint generated always as identity primary key,
 operation_id uuid not null references private.media_operations(id) on delete restrict,
 event_kind text not null check(event_kind in ('REGISTER','CLAIM','RENEW','REVIEW','EXPIRE','STATE_UPDATE')),
 old_status private.media_operation_state,
 new_status private.media_operation_state not null,
 old_lease_owner uuid,
 new_lease_owner uuid,
 old_lease_version bigint,
 new_lease_version bigint not null,
 old_state_version bigint,
 new_state_version bigint not null,
 actor_id uuid not null,
 request_actor_id uuid,
 database_role text not null,
 connection_role text not null,
 reason_code text,
 occurred_at timestamptz not null default clock_timestamp(),
 unique(operation_id,new_state_version)
);
alter table private.media_operation_events enable row level security;
revoke all on private.media_operation_events from public,anon,authenticated,service_role;
revoke all on sequence private.media_operation_events_id_seq from public,anon,authenticated,service_role;
create function private.media_capture_event() returns trigger
 language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare kind text; previous_status private.media_operation_state; previous_owner uuid;
 previous_fence bigint; previous_state bigint;
begin
 if tg_op='INSERT' then kind:='REGISTER';
 else
  previous_status:=old.status; previous_owner:=old.lease_owner;
  previous_fence:=old.lease_version; previous_state:=old.state_version;
  kind:=case when new.status='REVIEW_REQUIRED' and new.last_error_code='LEASE_EXPIRED' then 'EXPIRE'
   when new.status='REVIEW_REQUIRED' then 'REVIEW'
   when old.lease_owner is null and new.lease_owner is not null then 'CLAIM'
   when old.lease_owner=new.lease_owner and new.lease_expires_at is distinct from old.lease_expires_at then 'RENEW'
   else 'STATE_UPDATE' end;
 end if;
 insert into private.media_operation_events(operation_id,event_kind,old_status,new_status,
  old_lease_owner,new_lease_owner,old_lease_version,new_lease_version,old_state_version,new_state_version,
  actor_id,request_actor_id,database_role,connection_role,reason_code)
 values(new.id,kind,previous_status,new.status,previous_owner,new.lease_owner,previous_fence,
  new.lease_version,previous_state,new.state_version,new.actor_id,auth.uid(),current_user,session_user,new.last_error_code);
 return new;
end $$;
create trigger media_event_capture after insert or update on private.media_operations
 for each row execute function private.media_capture_event();
create function private.media_event_immutable() returns trigger
 language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
begin
 raise exception using errcode='PZ011',message='Media event ledger is immutable';
end $$;
create trigger media_event_no_change before update or delete on private.media_operation_events
 for each row execute function private.media_event_immutable();
create trigger media_event_no_truncate before truncate on private.media_operation_events
 for each statement execute function private.media_event_immutable();
revoke all on function private.media_guard_intent(),private.media_capture_event(),private.media_event_immutable()
 from public,anon,authenticated,service_role;

-- Trusted DB caller only. No RPC exposure; constrained definer ownership assigned below.
-- The caller must establish verified JWT claims; private.web_admin_role checks MFA and live session.
-- The declared input digest identifies retry intent; it is NOT validation evidence.
create function private.media_register(
 p_key uuid,p_kind private.media_operation_kind,p_product uuid,p_image uuid,
 p_old_path text,p_sha256 text,p_mime text,p_alt text,p_sort integer
) returns private.media_operations language plpgsql security invoker
 set search_path=pg_catalog,pg_temp as $$
declare
 a uuid:=auth.uid();
 r public.admin_role:=private.web_admin_role();
 h text; ext text; target text; allocated_image uuid; row_out private.media_operations;
begin
 if a is null or r is null or r not in ('super_admin','admin','editor') then
   raise exception using errcode='42501',message='Media intent forbidden'; end if;
 if p_kind is null or p_kind not in ('add','replace','unlink') or p_key is null or p_product is null then
   raise exception using errcode='22023',message='Invalid intent'; end if;
 if p_kind='unlink' and r not in ('super_admin','admin') then
   raise exception using errcode='42501',message='Unlink forbidden'; end if;
 if (p_kind='add' and (p_image is not null or p_old_path is not null or p_alt is null or p_sort is null or p_sort<0 or char_length(p_alt)>500))
 or (p_kind='replace' and (p_image is null or p_old_path is null or p_alt is not null or p_sort is not null))
 or (p_kind='unlink' and (p_image is null or p_old_path is null or p_sha256 is not null or p_mime is not null or p_alt is not null or p_sort is not null))
 then raise exception using errcode='22023',message='Invalid intent fields'; end if;
 if p_kind in ('add','replace') then
   ext:=case p_mime when 'image/jpeg' then 'jpg' when 'image/png' then 'png' when 'image/webp' then 'webp' else null end;
   if ext is null or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$' then
     raise exception using errcode='22023',message='Invalid input digest or MIME'; end if;
 end if;
 -- Canonical v1 JSONB; explicit null fields; no server-generated path/image ID in hash.
 h:=encode(sha256(convert_to(jsonb_build_object(
   'version',1,'actor',a,'kind',p_kind,'product',p_product,'image',p_image,
   'expected_path',p_old_path,'input_sha256',p_sha256,'mime',p_mime,
   'alt',p_alt,'sort_order',p_sort)::text,'UTF8')),'hex');
 select * into row_out from private.media_operations where principal_key='human:'||a::text and idempotency_key=p_key;
 if found then
   if row_out.request_hash<>h then raise exception using errcode='22023',message='Idempotency conflict'; end if;
   return row_out;
 end if;
 if not exists(select 1 from public.products where id=p_product) then
   raise exception using errcode='22023',message='Product unavailable'; end if;
 if p_kind in ('replace','unlink') and not exists(select 1 from public.product_images
    where id=p_image and product_id=p_product and storage_path=p_old_path) then
   raise exception using errcode='22023',message='Image intent stale'; end if;
 allocated_image:=case when p_kind='add' then gen_random_uuid() else p_image end;
 target:=case when p_kind='unlink' then p_old_path else 'products/'||p_product::text||'/'||gen_random_uuid()::text||'.'||ext end;
 insert into private.media_operations(principal_key,actor_id,idempotency_key,request_hash,operation_type,product_id,image_id,target_path,previous_path,requested_sha256,requested_mime,requested_alt,requested_sort_order)
 values('human:'||a::text,a,p_key,h,p_kind,p_product,allocated_image,target,
 case when p_kind='replace' then p_old_path else null end,p_sha256,p_mime,p_alt,p_sort)
 on conflict(principal_key,idempotency_key) do nothing returning * into row_out;
 if not found then
   select * into strict row_out from private.media_operations where principal_key='human:'||a::text and idempotency_key=p_key;
   if row_out.request_hash<>h then raise exception using errcode='22023',message='Idempotency conflict'; end if;
 end if;
 return row_out;
end $$;

-- Worker functions are granted only to the dedicated non-login worker role below.
-- An expired lease cannot be reclaimed for external writes: send to review.
create function private.media_claim(p_id uuid,p_worker uuid)
 returns private.media_operations language plpgsql security invoker
 set search_path=pg_catalog,pg_temp as $$
declare out_row private.media_operations; t timestamptz;
begin
 if p_worker is null then raise exception using errcode='22023',message='Worker required'; end if;
 perform 1 from private.media_operations where id=p_id for update;
 if not found then raise exception using errcode='PZ010',message='Operation not found'; end if;
 t:=clock_timestamp();
 update private.media_operations set lease_owner=p_worker,lease_expires_at=t+interval '5 minutes',
   lease_version=lease_version+1,state_version=state_version+1,attempt_count=attempt_count+1,updated_at=t
 where id=p_id and status='PENDING' and lease_owner is null and next_retry_at<=t
 returning * into out_row;
 if not found then raise exception using errcode='PZ010',message='Intent not claimable'; end if;
 return out_row;
end $$;
create function private.media_renew(p_id uuid,p_worker uuid,p_fence bigint,p_state bigint)
 returns private.media_operations language plpgsql security invoker
 set search_path=pg_catalog,pg_temp as $$
declare out_row private.media_operations; t timestamptz;
begin
 perform 1 from private.media_operations where id=p_id for update;
 if not found then raise exception using errcode='PZ010',message='Operation not found'; end if;
 t:=clock_timestamp();
 update private.media_operations set lease_expires_at=t+interval '5 minutes',state_version=state_version+1,updated_at=t
 where id=p_id and status='PENDING' and lease_owner=p_worker and lease_version=p_fence
   and state_version=p_state and lease_expires_at>t returning * into out_row;
 if not found then raise exception using errcode='PZ010',message='Stale worker'; end if;
 return out_row;
end $$;
create function private.media_mark_review(p_id uuid,p_worker uuid,p_fence bigint,p_state bigint)
 returns private.media_operations language plpgsql security invoker
 set search_path=pg_catalog,pg_temp as $$
declare out_row private.media_operations; t timestamptz;
begin
 perform 1 from private.media_operations where id=p_id for update;
 if not found then raise exception using errcode='PZ010',message='Operation not found'; end if;
 t:=clock_timestamp();
 update private.media_operations set status='REVIEW_REQUIRED',lease_owner=null,lease_expires_at=null,
   state_version=state_version+1,last_error_code='OUTCOME_UNKNOWN',updated_at=t
 where id=p_id and status='PENDING' and lease_owner=p_worker and lease_version=p_fence
   and state_version=p_state and lease_expires_at>t returning * into out_row;
 if not found then raise exception using errcode='PZ010',message='Stale worker'; end if;
 return out_row;
end $$;
create function private.media_expire_to_review(p_id uuid)
 returns private.media_operations language plpgsql security invoker
 set search_path=pg_catalog,pg_temp as $$
declare out_row private.media_operations; t timestamptz;
begin
 perform 1 from private.media_operations where id=p_id for update;
 if not found then raise exception using errcode='PZ010',message='Operation not found'; end if;
 t:=clock_timestamp();
 update private.media_operations set status='REVIEW_REQUIRED',lease_owner=null,lease_expires_at=null,
   lease_version=lease_version+1,state_version=state_version+1,last_error_code='LEASE_EXPIRED',updated_at=t
 where id=p_id and status='PENDING' and lease_expires_at<=t returning * into out_row;
 if not found then raise exception using errcode='PZ010',message='No expired lease'; end if;
 return out_row;
end $$;
revoke all on function private.media_register(uuid,private.media_operation_kind,uuid,uuid,text,text,text,text,integer),
 private.media_claim(uuid,uuid),private.media_renew(uuid,uuid,bigint,bigint),
 private.media_mark_review(uuid,uuid,bigint,bigint),private.media_expire_to_review(uuid)
 from public,anon,authenticated,service_role;

-- H10.2 role model (disposable PostgreSQL only, rolled back below).
-- Fail on role-name collision rather than inheriting unknown memberships.
-- A non-login, non-owner, non-BYPASSRLS function execution identity is necessary
-- for EXECUTE-only entrypoints. Never make the runtime a member of this identity.
create role timeless_h102_executor nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role timeless_h102_request nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role timeless_h102_worker nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema private to timeless_h102_executor,timeless_h102_request,timeless_h102_worker;
grant usage on schema public,auth to timeless_h102_executor;
grant usage on type public.admin_role to timeless_h102_executor;
grant usage on type private.media_operation_kind,private.media_operation_state,private.media_validation_source
 to timeless_h102_executor,timeless_h102_request,timeless_h102_worker;
grant execute on function auth.uid(),private.web_admin_role() to timeless_h102_executor;

-- Internal executor rights, not runtime rights. Explicit RLS, not RLS bypass.
grant select,insert on private.media_operations to timeless_h102_executor;
grant update(status,attempt_count,lease_owner,lease_expires_at,lease_version,state_version,next_retry_at,last_error_code,updated_at)
 on private.media_operations to timeless_h102_executor;
create policy h102_executor_read on private.media_operations for select to timeless_h102_executor using(true);
create policy h102_executor_insert on private.media_operations for insert to timeless_h102_executor with check(true);
create policy h102_executor_update on private.media_operations for update to timeless_h102_executor using(true) with check(true);
grant insert on private.media_operation_events to timeless_h102_executor;
grant usage on sequence private.media_operation_events_id_seq to timeless_h102_executor;
create policy h102_executor_event_insert on private.media_operation_events for insert to timeless_h102_executor with check(true);

-- Only the lookup columns needed by media_register; authorize against live MFA/profile.
grant select(id) on public.products to timeless_h102_executor;
grant select(id,product_id,storage_path) on public.product_images to timeless_h102_executor;
create policy h102_executor_product_lookup on public.products for select to timeless_h102_executor
 using ((select private.web_admin_role()) in ('super_admin','admin','editor'));
create policy h102_executor_image_lookup on public.product_images for select to timeless_h102_executor
 using ((select private.web_admin_role()) in ('super_admin','admin','editor'));

-- Ownership transfer needs CREATE on containing schema; remove immediately.
grant create on schema private to timeless_h102_executor;
alter function private.media_register(uuid,private.media_operation_kind,uuid,uuid,text,text,text,text,integer) owner to timeless_h102_executor;
alter function private.media_claim(uuid,uuid) owner to timeless_h102_executor;
alter function private.media_renew(uuid,uuid,bigint,bigint) owner to timeless_h102_executor;
alter function private.media_mark_review(uuid,uuid,bigint,bigint) owner to timeless_h102_executor;
alter function private.media_expire_to_review(uuid) owner to timeless_h102_executor;
revoke create on schema private from timeless_h102_executor;
alter function private.media_register(uuid,private.media_operation_kind,uuid,uuid,text,text,text,text,integer) security definer;
alter function private.media_claim(uuid,uuid) security definer;
alter function private.media_renew(uuid,uuid,bigint,bigint) security definer;
alter function private.media_mark_review(uuid,uuid,bigint,bigint) security definer;
alter function private.media_expire_to_review(uuid) security definer;
-- Existing fixed search_path is retained; all relation names are schema-qualified.
revoke all on function private.media_register(uuid,private.media_operation_kind,uuid,uuid,text,text,text,text,integer),
 private.media_claim(uuid,uuid),private.media_renew(uuid,uuid,bigint,bigint),
 private.media_mark_review(uuid,uuid,bigint,bigint),private.media_expire_to_review(uuid)
 from public,anon,authenticated,service_role,timeless_h102_request,timeless_h102_worker;
grant execute on function private.media_register(uuid,private.media_operation_kind,uuid,uuid,text,text,text,text,integer)
 to timeless_h102_request;
grant execute on function private.media_claim(uuid,uuid),private.media_renew(uuid,uuid,bigint,bigint),
 private.media_mark_review(uuid,uuid,bigint,bigint),private.media_expire_to_review(uuid)
 to timeless_h102_worker;
-- No actual login, password, membership or credential provisioned.
-- request role may only be reached by trusted server validating JWT signature and
-- claims before setting transaction-local request.jwt.claims. A GUC is NOT proof
-- of authenticity; never give untrusted callers a SQL connection or SET ROLE.
-- worker role may only be reached by trusted service binding its worker UUID.
-- No direct access to Storage or catalog mutations added to either runtime.
-- SECURITY DEFINER is limited to these private functions owned by the constrained
-- executor; trigger functions remain invoker. Test and advisor review required.

-- Future signatures, deliberately NOT created:
-- media_attest(id,worker,fence,state,verified_byte_digest,mime,size,width,height,validator_version)
-- media_confirm_upload(id,worker,fence,state,verified_storage_digest)
-- media_link(id,worker,fence,state) : DB atomic link + child retirement + immutable audit
-- media_unlink(id,worker,fence,state) : DB atomic unlink + child retirement + immutable audit
-- media_claim_cleanup(id,worker,fence,state) : requires persistent barrier, H10.3/H11
-- media_confirm_deleted(id,worker,fence,state) : trusted Storage evidence + reference recheck
-- Before promotion: test role grants and guards, trusted JWT/worker context,
-- request canonicalization tests, race/restart tests, security advisors.
-- Two private technical tables proposed; ten public tables unchanged.
-- Ledger captures original actor, JWT context, DB role and worker identifiers;
-- a trusted runtime identity mapping remains required before activation.
-- Existing direct Storage and product_images writers remain unchanged; no barrier yet.
-- Draft intentionally rolls back even if someone runs it as a script.
rollback;
