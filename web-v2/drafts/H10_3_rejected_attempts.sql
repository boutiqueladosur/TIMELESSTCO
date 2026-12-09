-- Reversible H10.3 rejection telemetry prototype. Disposable PostgreSQL only.
-- Requires H10.2 and H10.3 fixture schemas. No external calls or app credentials.
begin;
create role timeless_h103_reject_executor nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role timeless_h103_reject_reporter nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;

create table private.media_rejected_attempts(
 id uuid primary key default gen_random_uuid(),
 correlation_id uuid not null check(correlation_id<>'00000000-0000-0000-0000-000000000000'),
 -- The requested identifier may refer to an unknown operation. Do not fabricate
 -- an actor or path; both are looked up by the DB, not supplied by the reporter.
 operation_id uuid,
 operation_actor_id uuid,
 storage_path text check(char_length(storage_path)<=512 and storage_path !~ '[[:cntrl:]]'
  and storage_path ~ '^products/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$'),
 presented_worker_id uuid,
 presented_lease_version bigint check(presented_lease_version>=0),
 presented_state_version bigint check(presented_state_version>=0),
 error_code text not null check(error_code in ('PZ010','PZ012','42501')),
 action_type text not null check(action_type in ('SIM_BEGIN','SIM_FINISH','SIM_EXPIRE','RETIRE','QUARANTINE','LINK','RETRY_AUTHORIZE','RETRY_CONSUME','RETRY_COMPLETE')),
 check(error_code<>'42501' or action_type in ('RETRY_AUTHORIZE','RETRY_CONSUME','RETRY_COMPLETE')),
 reporter_role name not null,
 executor_role name not null,
 connection_role name not null,
 occurred_at timestamptz not null default clock_timestamp(),
 unique(correlation_id,error_code,action_type)
);
-- Only fixed enums, UUIDs, integers and canonical DB-derived path. No raw
-- exception messages, credentials, JWT, arbitrary actor or client headers.
-- PostgreSQL text cannot contain NUL; canonical regex rejects control chars.
create index h103_reject_op_idx on private.media_rejected_attempts(operation_id,occurred_at);
alter table private.media_rejected_attempts enable row level security;
revoke all on private.media_rejected_attempts from public,anon,authenticated,service_role,
 timeless_h102_request,timeless_h102_worker,timeless_h102_executor,
 timeless_h103_reject_reporter,timeless_h103_reject_executor;

create trigger h103_reject_no_change before update or delete or truncate
 on private.media_rejected_attempts for each statement execute function private.media_event_immutable();

grant usage on schema private to timeless_h103_reject_executor,timeless_h103_reject_reporter;
grant select(id,actor_id,target_path) on private.media_operations to timeless_h103_reject_executor;
create policy h103_reject_operation_lookup on private.media_operations for select
 to timeless_h103_reject_executor using(true);
grant select,insert on private.media_rejected_attempts to timeless_h103_reject_executor;
create policy h103_reject_insert on private.media_rejected_attempts for insert
 to timeless_h103_reject_executor with check(true);
create policy h103_reject_read on private.media_rejected_attempts for select
 to timeless_h103_reject_executor using(true);

-- Called ONLY by a trusted backend after the original transaction ends.
-- A reported rejection is not proof of a historical state transition, nor
-- permission to retry. In this prototype role assumption is done by CI owner.
-- Production service login/membership and trusted error capture are NOT set up.
-- current_user is the definer, session_user is the connection login, and
-- current_setting('role') is the role explicitly assumed by the connection.
-- An operation's original actor is not the identity of the rejected caller.
create function private.h103_record_rejection(
 p_correlation uuid,p_code text,p_action text,p_operation uuid,
 p_worker uuid,p_fence bigint,p_state bigint)
returns uuid language plpgsql security definer
set search_path=pg_catalog,pg_temp as $$
declare r name:=current_setting('role'); a uuid; path text;
 out_id uuid; existing private.media_rejected_attempts;
begin
 if r<>'timeless_h103_reject_reporter' or current_user<>'timeless_h103_reject_executor'
  then raise exception using errcode='42501',message='Rejection reporter forbidden';end if;
 if current_setting('transaction_isolation')<>'read committed' then
  raise exception using errcode='22023',message='Unsupported isolation';end if;
 if p_correlation is null or p_correlation='00000000-0000-0000-0000-000000000000'
  or p_code is null or p_code not in ('PZ010','PZ012','42501')
  or p_action is null or p_action not in ('SIM_BEGIN','SIM_FINISH','SIM_EXPIRE','RETIRE','QUARANTINE','LINK','RETRY_AUTHORIZE','RETRY_CONSUME','RETRY_COMPLETE')
  or (p_code='42501' and p_action not in ('RETRY_AUTHORIZE','RETRY_CONSUME','RETRY_COMPLETE'))
  or p_fence<0 or p_state<0 then
  raise exception using errcode='22023',message='Invalid rejection context';end if;
 select actor_id,target_path into a,path from private.media_operations where id=p_operation;
 insert into private.media_rejected_attempts(correlation_id,error_code,action_type,operation_id,
  operation_actor_id,storage_path,presented_worker_id,presented_lease_version,presented_state_version,
  reporter_role,executor_role,connection_role)
 values(p_correlation,p_code,p_action,p_operation,a,path,p_worker,p_fence,p_state,r,current_user,session_user)
 on conflict(correlation_id,error_code,action_type) do nothing returning id into out_id;
 if found then return out_id;end if;
 select * into strict existing from private.media_rejected_attempts
 where correlation_id=p_correlation and error_code=p_code and action_type=p_action;
 -- Compare caller and immutable presented context, not the current operation
 -- lookup, which may change from unknown to known after the original report.
 if (existing.operation_id,existing.presented_worker_id,existing.presented_lease_version,
     existing.presented_state_version,existing.reporter_role,existing.connection_role)
 is distinct from (p_operation,p_worker,p_fence,p_state,r,session_user::name)
 then raise exception using errcode='22023',message='Rejection idempotency conflict';end if;
 return existing.id;
end $$;
grant create on schema private to timeless_h103_reject_executor;
alter function private.h103_record_rejection(uuid,text,text,uuid,uuid,bigint,bigint)
 owner to timeless_h103_reject_executor;
revoke create on schema private from timeless_h103_reject_executor;
revoke all on function private.h103_record_rejection(uuid,text,text,uuid,uuid,bigint,bigint)
 from public,anon,authenticated,service_role,timeless_h102_request,timeless_h102_worker,timeless_h102_executor;
grant execute on function private.h103_record_rejection(uuid,text,text,uuid,uuid,bigint,bigint)
 to timeless_h103_reject_reporter;
-- No login/member grants, no operation mutation, no retry or deletion enabled.
rollback;
