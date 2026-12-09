-- H10.3 barrier prototype, NOT a migration. PostgreSQL disposable fixture only.
-- Requires migrations 01-03 and committed test-only H10.2 draft.
-- H10.2 source remains unchanged; this draft extends its gate for fixture-only
-- unlink/cleanup transitions. No DELETING/DELETED or external Storage call.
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
-- No production import/backfill, writer admission or actual DELETING/DELETED.

-- Integrated retirement prototype. Changes H10.2 phase gate ONLY inside this
-- reversible H10.3 test draft; H10.2 source and its standalone CI remain intact.
-- No replace/link completion, DELETING, DELETED or external API authorization.
alter table private.media_operations drop constraint h102_phase_gate;
alter table private.media_operations add constraint h103_phase_gate check (
 (operation_type in ('add','replace','unlink') and status in ('PENDING','REVIEW_REQUIRED')
    and validation_source='none' and validator_version is null and validated_by is null and validated_at is null
    and content_sha256 is null and mime_type is null and size_bytes is null and width is null and height is null
    and cleanup_after is null and completed_at is null and (status='PENDING' or lease_owner is null))
 or (operation_type='unlink' and status='UNLINKED' and completed_at is not null
     and cleanup_after is null and lease_owner is null and validation_source='none'
     and validator_version is null and validated_by is null and validated_at is null
     and content_sha256 is null and mime_type is null and size_bytes is null and width is null and height is null)
 or (operation_type='cleanup' and status in ('RETIRED','QUARANTINED','REVIEW_REQUIRED')
     and parent_operation_id is not null and image_id is not null and cleanup_after is not null
     and completed_at is null and (status='QUARANTINED' or lease_owner is null) and validation_source='none'
     and validator_version is null and validated_by is null and validated_at is null
     and content_sha256 is null and mime_type is null and size_bytes is null and width is null and height is null)
);
create or replace function private.media_guard_intent() returns trigger
 language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare mutable_fields text[]:=array['status','attempt_count','lease_owner','lease_expires_at',
 'lease_version','state_version','next_retry_at','last_error_code','updated_at'];
begin
 if tg_op<>'UPDATE' then
  raise exception using errcode='PZ011',message='Media intent cannot be removed';
 end if;
 if old.operation_type='unlink' and old.status='PENDING' and new.status='UNLINKED' then
  mutable_fields:=array_append(mutable_fields,'completed_at');
 end if;
 if old.operation_type='cleanup' and not ((old.status='RETIRED' and new.status='QUARANTINED')
  or (old.status='QUARANTINED' and new.status in ('QUARANTINED','REVIEW_REQUIRED'))) then
  raise exception using errcode='PZ011',message='Cleanup transition not enabled';
 end if;
 if old.status='UNLINKED' then
  raise exception using errcode='PZ011',message='Completed unlink is frozen';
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
-- One child per successful unlink; one cleanup per path is already enforced.
create unique index h103_cleanup_parent_uq on private.media_operations(parent_operation_id)
 where operation_type='cleanup';

-- Owner-only fixture entrypoint; no direct runtime grants. Re-check actor's live
-- admin session; worker lease is required for a new transition, not exact replay.
-- Key lock precedes parent lock; no network call inside the transaction.
create function private.h103_retire_intent(p_parent uuid,p_worker uuid,p_fence bigint,p_state bigint)
returns private.media_operations language plpgsql security invoker
set search_path=pg_catalog,pg_temp as $$
declare p private.media_operations; k private.media_keys; child private.media_operations;
 t timestamptz; r public.admin_role;
begin
 if current_setting('transaction_isolation')<>'read committed' then
  raise exception using errcode='PZ012',message='Unsupported media isolation';end if;
 select * into p from private.media_operations where id=p_parent and operation_type='unlink';
 if not found then raise exception using errcode='PZ012',message='Unlink intent required';end if;
 select * into k from private.media_keys where bucket_id='catalog-media' and storage_path=p.target_path for update;
 if not found or k.product_id<>p.product_id then raise exception using errcode='PZ012',message='Untracked media key';end if;
 select * into strict p from private.media_operations where id=p_parent for update;
 t:=clock_timestamp();
 r:=private.web_admin_role();
 if auth.uid() is distinct from p.actor_id or r is null or r not in ('admin','super_admin') then
  raise exception using errcode='42501',message='Unlink actor forbidden';end if;
 if p.status='UNLINKED' then
  select * into strict child from private.media_operations where parent_operation_id=p.id and operation_type='cleanup';
  if k.gate<>'CLOSED' or exists(select 1 from public.product_images where storage_path=p.target_path) then
   raise exception using errcode='PZ012',message='Retirement replay inconsistent';end if;
  return child;
 end if;
 if p.status<>'PENDING' or p.lease_owner is distinct from p_worker or p_worker is null
  or p.lease_version is distinct from p_fence or p.state_version is distinct from p_state
  or p.lease_expires_at is null or p.lease_expires_at<=t then
  raise exception using errcode='PZ010',message='Stale unlink worker';end if;
 k:=private.h103_retire(p.target_path,p.image_id);
 -- Parent terminal and child registration both emit immutable H10.2 events.
 update private.media_operations set status='UNLINKED',completed_at=clock_timestamp(),
  lease_owner=null,lease_expires_at=null,state_version=state_version+1,updated_at=clock_timestamp()
 where id=p.id;
 insert into private.media_operations(principal_key,actor_id,idempotency_key,request_hash,
  operation_type,status,product_id,image_id,target_path,parent_operation_id,cleanup_after)
 values('cleanup:'||p.id,p.actor_id,p.id,
  encode(sha256(convert_to(jsonb_build_object('version',1,'parent',p.id,'path',p.target_path,
   'product',p.product_id,'image',p.image_id)::text,'UTF8')),'hex'),
  'cleanup','RETIRED',p.product_id,p.image_id,p.target_path,p.id,k.cleanup_after)
 returning * into child;
 return child;
end $$;

-- Quarantine only on known synthetic drain. The grace deadline is immutable in
-- the child and must agree with the key. A longer key deadline blocks this
-- prototype until reviewed; no automatic shortening or deletion authorization.
create function private.h103_quarantine(p_child uuid)
returns private.media_operations language plpgsql security invoker
set search_path=pg_catalog,pg_temp as $$
declare c private.media_operations; k private.media_keys; t timestamptz;
begin
 if current_setting('transaction_isolation')<>'read committed' then
  raise exception using errcode='PZ012',message='Unsupported media isolation';end if;
 select * into c from private.media_operations where id=p_child and operation_type='cleanup';
 if not found then raise exception using errcode='PZ012',message='Cleanup intent required';end if;
 select * into k from private.media_keys where bucket_id='catalog-media' and storage_path=c.target_path for update;
 if not found then raise exception using errcode='PZ012',message='Missing key';end if;
 select * into strict c from private.media_operations where id=p_child for update;
 t:=clock_timestamp();
 if c.status<>'RETIRED' or k.gate<>'CLOSED' or k.product_id<>c.product_id
  or k.cleanup_after is distinct from c.cleanup_after or k.simulated_drain_at is null
  or exists(select 1 from public.product_images where storage_path=c.target_path)
  or exists(select 1 from private.media_operations where id<>c.id
   and (target_path=c.target_path or previous_path=c.target_path)
   and (status in ('PENDING','VALIDATED','UPLOADED','REVIEW_REQUIRED') or lease_expires_at>t))
 then raise exception using errcode='PZ012',message='Quarantine blocked';end if;
 update private.media_operations set status='QUARANTINED',state_version=state_version+1,updated_at=t
 where id=c.id returning * into c;
 return c;
end $$;
revoke all on function private.h103_retire_intent(uuid,uuid,bigint,bigint),private.h103_quarantine(uuid)
 from public,anon,authenticated,service_role,timeless_h102_executor,timeless_h102_request,timeless_h102_worker;
-- Fixture-only original h103_retire is retained for low-level race testing;
-- no app role may invoke either retirement entrypoint. The child event plus
-- parent event establish committed transitions, not rejected-attempt logs.
-- H11 writer admission, real identity binding and replacement pending.


-- B08 simulation protocol: fixture-owner only. This is NOT a deletion
-- authorization. A committed simulation lease represents an ambiguous attempt
-- until outcome or expiry is recorded. No DELETING/DELETED or Storage I/O.
create function private.h103_sim_lock(p_child uuid)
returns private.media_operations language plpgsql security invoker
set search_path=pg_catalog,pg_temp as $$
declare c private.media_operations; k private.media_keys;
begin
 if current_setting('transaction_isolation')<>'read committed' then
  raise exception using errcode='PZ012',message='Unsupported media isolation';end if;
 select * into c from private.media_operations where id=p_child and operation_type='cleanup';
 if not found then raise exception using errcode='PZ012',message='Cleanup intent required';end if;
 select * into k from private.media_keys where bucket_id='catalog-media' and storage_path=c.target_path for update;
 if not found or k.gate<>'CLOSED' or k.product_id<>c.product_id then
  raise exception using errcode='PZ012',message='Closed key required';end if;
 select * into strict c from private.media_operations where id=p_child for update;
 return c;
end $$;

create function private.h103_sim_begin(p_child uuid,p_worker uuid)
returns private.media_operations language plpgsql security invoker
set search_path=pg_catalog,pg_temp as $$
declare c private.media_operations; k private.media_keys; t timestamptz;
begin
 c:=private.h103_sim_lock(p_child);
 t:=clock_timestamp();
 select * into strict k from private.media_keys where bucket_id='catalog-media' and storage_path=c.target_path;
 if p_worker is null or p_worker='00000000-0000-0000-0000-000000000000'
  or c.status<>'QUARANTINED' or c.lease_owner is not null or c.last_error_code is not null
  or c.cleanup_after>t or k.cleanup_after is distinct from c.cleanup_after
  or k.simulated_drain_at is null or c.next_retry_at>t
  or exists(select 1 from public.product_images where storage_path=c.target_path)
  or exists(select 1 from private.media_operations where id<>c.id
   and (target_path=c.target_path or previous_path=c.target_path)
   and (status in ('PENDING','VALIDATED','UPLOADED','REVIEW_REQUIRED') or lease_expires_at>t))
 then raise exception using errcode='PZ012',message='Simulation preflight blocked';end if;
 update private.media_operations set lease_owner=p_worker,lease_expires_at=t+interval '5 minutes',
  lease_version=lease_version+1,state_version=state_version+1,attempt_count=attempt_count+1,updated_at=t
 where id=c.id returning * into c;
 return c;
end $$;

create function private.h103_sim_finish(p_child uuid,p_worker uuid,p_fence bigint,p_state bigint,p_outcome text)
returns private.media_operations language plpgsql security invoker
set search_path=pg_catalog,pg_temp as $$
declare c private.media_operations; t timestamptz; code text;
begin
 c:=private.h103_sim_lock(p_child);
 t:=clock_timestamp();
 if c.status<>'QUARANTINED' or c.lease_owner is distinct from p_worker or p_worker is null
  or c.lease_version is distinct from p_fence or c.state_version is distinct from p_state
  or c.lease_expires_at is null or c.lease_expires_at<=t then
  raise exception using errcode='PZ010',message='Stale simulation worker';end if;
 code:=case p_outcome when 'TIMEOUT' then 'SIM_TIMEOUT' when 'NETWORK' then 'SIM_NETWORK'
  when 'LOST_RESPONSE' then 'SIM_LOST_RESPONSE' when 'SUCCESS' then 'SIM_SUCCESS_NO_DELETE' else null end;
 if code is null then raise exception using errcode='22023',message='Unknown simulated outcome';end if;
 -- Even simulated success is not evidence of actual removal. No automatic retry.
 update private.media_operations set status=case when p_outcome='SUCCESS'
  then 'QUARANTINED'::private.media_operation_state else 'REVIEW_REQUIRED'::private.media_operation_state end,
  lease_owner=null,lease_expires_at=null,state_version=state_version+1,last_error_code=code,updated_at=t
 where id=c.id returning * into c;
 return c;
end $$;

-- Independent recovery of an expired attempt after a crash/restart. No stale
-- completion and no re-opening. REVIEW_REQUIRED remains frozen for review.
create function private.h103_sim_expire(p_child uuid)
returns private.media_operations language plpgsql security invoker
set search_path=pg_catalog,pg_temp as $$
declare c private.media_operations; t timestamptz;
begin
 c:=private.h103_sim_lock(p_child);
 t:=clock_timestamp();
 if c.status<>'QUARANTINED' or c.lease_owner is null
  or c.lease_expires_at is null or c.lease_expires_at>t then
  raise exception using errcode='PZ010',message='Simulation lease not expired';end if;
 update private.media_operations set status='REVIEW_REQUIRED',lease_owner=null,lease_expires_at=null,
  lease_version=lease_version+1,state_version=state_version+1,last_error_code='LEASE_EXPIRED',updated_at=t
 where id=c.id returning * into c;
 return c;
end $$;
revoke all on function private.h103_sim_lock(uuid),private.h103_sim_begin(uuid,uuid),
 private.h103_sim_finish(uuid,uuid,bigint,bigint,text),private.h103_sim_expire(uuid)
 from public,anon,authenticated,service_role,timeless_h102_executor,timeless_h102_request,timeless_h102_worker;
-- No runtime grants. These are fixture-only owner entrypoints. Rejected-attempt
-- telemetry and reviewed retry authorization are separate future work.

rollback;
