begin;
do $$
declare r record; n private.media_operations;
begin
 if exists(select 1 from private.media_operation_events e left join private.media_operations m on m.id=e.operation_id where m.id is null) then raise exception 'Orphan event';end if;
 if exists(select 1 from private.media_operations m where not exists(select 1 from private.media_operation_events e where e.operation_id=m.id and e.new_state_version=m.state_version and e.new_status=m.status)) then raise exception 'Missing current event';end if;
 for r in select id from private.media_operations where status='PENDING' and lease_expires_at<=clock_timestamp() loop
  n:=private.media_expire_to_review(r.id);
  if n.status<>'REVIEW_REQUIRED' or n.lease_owner is not null then raise exception 'Recovery mismatch';end if;
 end loop;
 if exists(select 1 from private.media_operations where status='PENDING' and lease_expires_at<=clock_timestamp()) then raise exception 'Expired lease unresolved';end if;
end $$;
rollback;
select 'H102_RESTART_RECOVERY_PASSED (reversible; active leases deliberately preserved)';
