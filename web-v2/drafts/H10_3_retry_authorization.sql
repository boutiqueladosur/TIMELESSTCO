-- Reversible H10.3 retry authorization fixture. No migration or external I/O.
-- Logical authorization/verification phases are metadata until completion.
-- Completed simulated evidence may return to QUARANTINED, never deletion. One lifetime authorization per cleanup intent in this
-- prototype, no renewal/reissue/reset. No change to H10.2 source.
begin;
alter table private.media_operations
 add column retry_authorization_id uuid,
 add column retry_authorized_by uuid,
 add column retry_session_id uuid,
 add column retry_authorized_at timestamptz,
 add column retry_expires_at timestamptz,
 add column retry_reason_code text,
 add column retry_evidence_id uuid,
 add column retry_expected_lease bigint,
 add column retry_expected_state bigint,
 add column retry_consumed_at timestamptz,
 add column retry_result text,
 add column retry_finished_at timestamptz,
 add column retry_result_gate_version bigint,
 add constraint h103_retry_result_shape check (
 (retry_result is null and retry_finished_at is null and retry_result_gate_version is null)
 or (retry_result is not null and retry_result in ('SIM_CONFIRMED','SIM_INCONCLUSIVE')
  and retry_authorization_id is not null and retry_consumed_at is not null
  and retry_finished_at is not null and retry_finished_at>=retry_consumed_at and retry_finished_at<retry_expires_at
  and retry_result_gate_version is not null and retry_result_gate_version>=0
  and lease_owner is null and ((retry_result='SIM_CONFIRMED' and status='QUARANTINED'
    and cleanup_after>=retry_finished_at+interval '24 hours' and last_error_code is not distinct from 'SIM_REVERIFIED_NO_DELETE')
   or (retry_result='SIM_INCONCLUSIVE' and status='REVIEW_REQUIRED' and last_error_code is not distinct from 'SIM_REVERIFY_UNCERTAIN')))),
 add constraint h103_retry_shape check (
 (retry_authorization_id is null and retry_authorized_by is null and retry_session_id is null
  and retry_authorized_at is null and retry_expires_at is null and retry_reason_code is null
  and retry_evidence_id is null and retry_expected_lease is null and retry_expected_state is null and retry_consumed_at is null)
 or (operation_type='cleanup' and (status='REVIEW_REQUIRED' or (status='QUARANTINED' and retry_result is not null and retry_result='SIM_CONFIRMED')) and lease_owner is null
  and retry_authorization_id is not null and retry_authorized_by is not null and retry_session_id is not null
  and retry_authorized_at is not null and retry_expires_at is not null
  and retry_expires_at=retry_authorized_at+interval '10 minutes'
  and retry_reason_code is not null and retry_reason_code in ('AMBIGUOUS_OUTCOME','EXPIRED_ATTEMPT','MANUAL_REVIEW')
  and retry_evidence_id is not null and retry_expected_lease is not null and retry_expected_lease>=0
  and retry_expected_state is not null and retry_expected_state>=0
  and (retry_consumed_at is null or (retry_consumed_at>=retry_authorized_at and retry_consumed_at<retry_expires_at))));
create unique index h103_retry_id_uq on private.media_operations(retry_authorization_id) where retry_authorization_id is not null;
alter table private.media_operation_events
 add column retry_authorization_id uuid,
 add column retry_authorized_by uuid,
 add column retry_session_id uuid,
 add column retry_authorized_at timestamptz,
 add column retry_expires_at timestamptz,
 add column retry_reason_code text,
 add column retry_evidence_id uuid,
 add column retry_consumed_at timestamptz,
 add column retry_expected_lease bigint,
 add column retry_expected_state bigint,
 add column retry_result text,
 add column retry_finished_at timestamptz,
 add column retry_result_gate_version bigint,
 add column retry_cleanup_after timestamptz;
alter table private.media_operation_events drop constraint media_operation_events_event_kind_check;
alter table private.media_operation_events add constraint media_operation_events_event_kind_check
 check(event_kind in ('REGISTER','CLAIM','RENEW','REVIEW','EXPIRE','STATE_UPDATE','RETRY_AUTHORIZED','REVERIFYING','REVERIFY_CONFIRMED','REVERIFY_UNCERTAIN'));
create or replace function private.media_guard_intent() returns trigger
 language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare mutable_fields text[]:=array['status','attempt_count','lease_owner','lease_expires_at',
 'lease_version','state_version','next_retry_at','last_error_code','updated_at'];
begin
 if tg_op<>'UPDATE' then
  raise exception using errcode='PZ011',message='Media intent cannot be removed';
 end if;

 -- Final result is immutable, including after returning to quarantine.
 if old.retry_result is not null then
  raise exception using errcode='PZ011',message='Reverification result frozen';
 end if;
 if old.operation_type='cleanup' and old.status='REVIEW_REQUIRED'
  and old.retry_consumed_at is not null and new.retry_result is not null then
  if (to_jsonb(new)-array['status','cleanup_after','retry_result','retry_finished_at',
   'retry_result_gate_version','last_error_code','state_version','updated_at'])
   is distinct from (to_jsonb(old)-array['status','cleanup_after','retry_result','retry_finished_at',
   'retry_result_gate_version','last_error_code','state_version','updated_at'])
   or new.state_version<>old.state_version+1 or new.cleanup_after<old.cleanup_after
   or (new.retry_result='SIM_INCONCLUSIVE' and new.cleanup_after is distinct from old.cleanup_after) then
   raise exception using errcode='PZ011',message='Invalid reverification result';end if;
  return new;
 end if;
 -- Review stays frozen; only owner-only, metadata-only authorization and
 -- consumption are allowed. No reset to QUARANTINED, no external operation.
 if old.operation_type='cleanup' and old.status='REVIEW_REQUIRED' and new.status='REVIEW_REQUIRED' then
  if (to_jsonb(new)-array['retry_authorization_id','retry_authorized_by','retry_session_id',
    'retry_authorized_at','retry_expires_at','retry_reason_code','retry_evidence_id',
    'retry_expected_lease','retry_expected_state','retry_consumed_at','state_version','updated_at'])
    is distinct from (to_jsonb(old)-array['retry_authorization_id','retry_authorized_by','retry_session_id',
    'retry_authorized_at','retry_expires_at','retry_reason_code','retry_evidence_id',
    'retry_expected_lease','retry_expected_state','retry_consumed_at','state_version','updated_at'])
    or new.state_version<>old.state_version+1 then
   raise exception using errcode='PZ011',message='Invalid review authorization mutation';end if;
  if old.retry_authorization_id is null and new.retry_authorization_id is not null and new.retry_consumed_at is null
    and new.retry_expected_lease=old.lease_version and new.retry_expected_state=old.state_version then return new;end if;
  if old.retry_authorization_id is not null and old.retry_consumed_at is null and new.retry_consumed_at is not null
   and (to_jsonb(new)-array['retry_consumed_at','state_version','updated_at'])
     is not distinct from (to_jsonb(old)-array['retry_consumed_at','state_version','updated_at']) then return new;end if;
  raise exception using errcode='PZ011',message='Review authorization immutable or consumed';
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
create or replace function private.media_capture_event() returns trigger
 language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare kind text; previous_status private.media_operation_state; previous_owner uuid;
 previous_fence bigint; previous_state bigint;
begin
 if tg_op='INSERT' then kind:='REGISTER';
 else
  previous_status:=old.status; previous_owner:=old.lease_owner;
  previous_fence:=old.lease_version; previous_state:=old.state_version;
  kind:=case when old.retry_result is null and new.retry_result='SIM_CONFIRMED' then 'REVERIFY_CONFIRMED'
   when old.retry_result is null and new.retry_result='SIM_INCONCLUSIVE' then 'REVERIFY_UNCERTAIN'
   when old.retry_authorization_id is null and new.retry_authorization_id is not null then 'RETRY_AUTHORIZED'
   when old.retry_consumed_at is null and new.retry_consumed_at is not null then 'REVERIFYING'
   when new.status='REVIEW_REQUIRED' and new.last_error_code='LEASE_EXPIRED' then 'EXPIRE'
   when new.status='REVIEW_REQUIRED' then 'REVIEW'
   when old.lease_owner is null and new.lease_owner is not null then 'CLAIM'
   when old.lease_owner=new.lease_owner and new.lease_expires_at is distinct from old.lease_expires_at then 'RENEW'
   else 'STATE_UPDATE' end;
 end if;
 insert into private.media_operation_events(operation_id,event_kind,old_status,new_status,
  old_lease_owner,new_lease_owner,old_lease_version,new_lease_version,old_state_version,new_state_version,
  actor_id,request_actor_id,database_role,connection_role,reason_code,retry_authorization_id,retry_authorized_by,retry_session_id,retry_authorized_at,retry_expires_at,retry_reason_code,retry_evidence_id,retry_consumed_at,retry_expected_lease,retry_expected_state,retry_result,retry_finished_at,retry_result_gate_version,retry_cleanup_after)
 values(new.id,kind,previous_status,new.status,previous_owner,new.lease_owner,previous_fence,
  new.lease_version,previous_state,new.state_version,new.actor_id,auth.uid(),current_user,session_user,new.last_error_code,new.retry_authorization_id,new.retry_authorized_by,new.retry_session_id,new.retry_authorized_at,new.retry_expires_at,new.retry_reason_code,new.retry_evidence_id,new.retry_consumed_at,new.retry_expected_lease,new.retry_expected_state,new.retry_result,new.retry_finished_at,new.retry_result_gate_version,case when new.retry_result is not null then new.cleanup_after else null end);
 return new;
end $$;

-- Owner-only simulation. Auth fixture checks use the actual DB clock AFTER
-- both locks. No trusted JWT verification in this environment.
create function private.h103_retry_admin()
returns uuid language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare a uuid:=auth.uid(); sid text:=auth.jwt()->>'session_id';
begin
 if a is null or sid is null or auth.jwt()->>'aal' is distinct from 'aal2'
  or not exists(select 1 from public.profiles p join auth.sessions s on s.user_id=p.id
    where p.id=a and p.is_active and p.role in ('admin','super_admin') and s.id::text=sid
    and s.aal::text='aal2' and (s.not_after is null or s.not_after>clock_timestamp()))
 then raise exception using errcode='42501',message='Retry administrator forbidden';end if;
 return a;
end $$;

-- Conservative product-wide conflict check in fixture only. H11 still must
-- serialize writer admission; this snapshot does not prove external writer drain.
create function private.h103_retry_preflight(p_child uuid)
returns private.media_operations language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare c private.media_operations; k private.media_keys; t timestamptz;
begin
 c:=private.h103_sim_lock(p_child);
 t:=clock_timestamp();
 select * into strict k from private.media_keys where bucket_id='catalog-media' and storage_path=c.target_path;
 if c.status<>'REVIEW_REQUIRED' or c.lease_owner is not null or c.cleanup_after>t
  or k.cleanup_after is distinct from c.cleanup_after or k.simulated_drain_at is null
  or exists(select 1 from public.product_images where storage_path=c.target_path)
  or exists(select 1 from private.media_operations where id<>c.id and
    (product_id=c.product_id or target_path=c.target_path or previous_path=c.target_path)
    and (status in ('PENDING','VALIDATED','UPLOADED','REVIEW_REQUIRED') or lease_expires_at>t))
 then raise exception using errcode='PZ012',message='Retry preflight blocked';end if;
 return c;
end $$;

create function private.h103_authorize_retry(p_child uuid,p_authorization uuid,p_fence bigint,p_state bigint,p_reason text,p_evidence uuid)
returns private.media_operations language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare c private.media_operations; a uuid; sid uuid; t timestamptz;
begin
 -- Verify authorization before disclosing any operation-dependent outcome.
 perform private.h103_retry_admin();
 c:=private.h103_retry_preflight(p_child);
 a:=private.h103_retry_admin(); sid:=(auth.jwt()->>'session_id')::uuid; t:=clock_timestamp();
 if p_authorization is null or p_authorization='00000000-0000-0000-0000-000000000000'
  or p_evidence is null or p_evidence='00000000-0000-0000-0000-000000000000'
  or p_fence is null or p_state is null or p_fence<0 or p_state<0
  or p_reason is null or p_reason not in ('AMBIGUOUS_OUTCOME','EXPIRED_ATTEMPT','MANUAL_REVIEW')
 then raise exception using errcode='PZ012',message='Invalid retry context';end if;
 if c.retry_authorization_id is not null then
  if c.retry_consumed_at is null and c.retry_expires_at>t and
    (c.retry_authorization_id,c.retry_authorized_by,c.retry_session_id,c.retry_expected_lease,c.retry_expected_state,c.retry_reason_code,c.retry_evidence_id)
    is not distinct from (p_authorization,a,sid,p_fence,p_state,p_reason,p_evidence) then return c;end if;
  raise exception using errcode='PZ010',message='Authorization exists, expired or consumed';
 end if;
 if c.lease_version<>p_fence or c.state_version<>p_state then
  raise exception using errcode='PZ010',message='Stale review version';end if;
 begin
  update private.media_operations set retry_authorization_id=p_authorization,retry_authorized_by=a,
   retry_session_id=sid,retry_authorized_at=t,retry_expires_at=t+interval '10 minutes',
   retry_reason_code=p_reason,retry_evidence_id=p_evidence,retry_expected_lease=p_fence,
   retry_expected_state=p_state,state_version=state_version+1,updated_at=t
  where id=c.id returning * into c;
 exception when unique_violation then
  raise exception using errcode='PZ012',message='Authorization identifier already bound';
 end;
 return c;
end $$;

-- Consume once, only with same live admin/session and current versions.
-- This only starts logical REVERIFYING; no external call or release of review.
create function private.h103_consume_retry(p_child uuid,p_authorization uuid,p_fence bigint,p_state bigint)
returns private.media_operations language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare c private.media_operations; a uuid; t timestamptz;
begin
 perform private.h103_retry_admin();
 c:=private.h103_retry_preflight(p_child);
 a:=private.h103_retry_admin(); t:=clock_timestamp();
 if c.retry_authorization_id is null or c.retry_authorization_id is distinct from p_authorization
  or c.retry_authorized_by is distinct from a or c.retry_session_id::text is distinct from auth.jwt()->>'session_id'
  or c.retry_consumed_at is not null or c.retry_expires_at<=t
  or c.lease_version is distinct from p_fence or c.state_version is distinct from p_state then
  raise exception using errcode='PZ010',message='Retry authorization invalid or consumed';end if;
 update private.media_operations set retry_consumed_at=t,state_version=state_version+1,updated_at=t
 where id=c.id returning * into c;
 return c;
end $$;
revoke all on function private.h103_retry_admin(),private.h103_retry_preflight(uuid),
 private.h103_authorize_retry(uuid,uuid,bigint,bigint,text,uuid),private.h103_consume_retry(uuid,uuid,bigint,bigint)
 from public,anon,authenticated,service_role,timeless_h102_executor,timeless_h102_request,timeless_h102_worker,
 timeless_h103_reject_executor,timeless_h103_reject_reporter;

-- Complete a consumed authorization once, inside its original validity.
-- p_outcome is deliberately a simulation-only fixture assertion; matching
-- evidence UUID is NOT verification of an external attestation. No network.
-- The key lock is acquired before the operation lock by retry_preflight.
-- SIM_CONFIRMED means mock evidence sufficient to re-quarantine only.
create function private.h103_complete_reverification(
 p_child uuid,p_authorization uuid,p_fence bigint,p_state bigint,p_evidence uuid,p_outcome text)
returns private.media_operations language plpgsql security invoker set search_path=pg_catalog,pg_temp as $$
declare c private.media_operations; k private.media_keys; a uuid; t timestamptz; deadline timestamptz;
begin
 perform private.h103_retry_admin();
 c:=private.h103_retry_preflight(p_child);
 a:=private.h103_retry_admin();
 t:=clock_timestamp();
 if c.retry_authorization_id is null or c.retry_authorization_id is distinct from p_authorization
  or c.retry_authorized_by is distinct from a or c.retry_session_id::text is distinct from auth.jwt()->>'session_id'
  or c.retry_consumed_at is null or c.retry_result is not null or c.retry_expires_at<=t
  or c.lease_version is distinct from p_fence or c.state_version is distinct from p_state then
  raise exception using errcode='PZ010',message='Reverification authorization stale or unavailable';end if;
 if p_evidence is null or c.retry_evidence_id is distinct from p_evidence
  or p_outcome is null or p_outcome not in ('SIM_CONFIRMED','SIM_INCONCLUSIVE') then
  raise exception using errcode='PZ012',message='Reverification evidence mismatch';end if;
 select * into strict k from private.media_keys where bucket_id='catalog-media' and storage_path=c.target_path;
 deadline:=c.cleanup_after;
 if p_outcome='SIM_CONFIRMED' then
  deadline:=greatest(k.cleanup_after,c.cleanup_after,t+interval '24 hours');
  update private.media_keys set cleanup_after=deadline,simulated_drain_at=t,
   gate_version=gate_version+1,updated_at=t
   where bucket_id='catalog-media' and storage_path=c.target_path returning * into k;
 end if;
 update private.media_operations set
  status=case when p_outcome='SIM_CONFIRMED' then 'QUARANTINED'::private.media_operation_state
   else 'REVIEW_REQUIRED'::private.media_operation_state end,
  cleanup_after=deadline,retry_result=p_outcome,retry_finished_at=t,retry_result_gate_version=k.gate_version,
  last_error_code=case when p_outcome='SIM_CONFIRMED' then 'SIM_REVERIFIED_NO_DELETE' else 'SIM_REVERIFY_UNCERTAIN' end,
  state_version=state_version+1,updated_at=t where id=c.id returning * into c;
 -- Non-null last_error_code also blocks existing h103_sim_begin; no new
 -- automatic attempt even when the renewed grace expires.
 return c;
end $$;
revoke all on function private.h103_complete_reverification(uuid,uuid,bigint,bigint,uuid,text)
 from public,anon,authenticated,service_role,timeless_h102_executor,timeless_h102_request,timeless_h102_worker,
 timeless_h103_reject_executor,timeless_h103_reject_reporter;
-- Fixture only; no trusted evidence verification, runtime grant or physical deletion.

rollback;
