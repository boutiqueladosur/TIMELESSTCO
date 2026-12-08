-- H10.2 reversible regression body. MUST be concatenated inside the draft's
-- BEGIN/ROLLBACK (before final ROLLBACK) on a disposable Supabase-compatible DB.
-- Do not run on production or as an independent script. No Storage API or metadata writes.
do $$
declare
 c uuid; p uuid; u uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
 u2 uuid:=gen_random_uuid(); s2 uuid:=gen_random_uuid();
 k uuid:=gen_random_uuid(); k2 uuid:=gen_random_uuid(); w1 uuid:=gen_random_uuid(); w2 uuid:=gen_random_uuid();
 a private.media_operations; b private.media_operations; l private.media_operations; n private.media_operations;
 claims jsonb; claims2 jsonb; role_name text; privilege_name text; f record;
 objects_before bigint; refs_before bigint; public_tables_before integer;
 digest text:=repeat('a',64); suffix text:=replace(gen_random_uuid()::text,'-','');
begin
 select count(*) into objects_before from storage.objects where bucket_id='catalog-media';
 select count(*) into refs_before from public.product_images;
 select count(*) into public_tables_before from pg_tables where schemaname='public';
 if public_tables_before<>10 then raise exception 'Wrong test schema: expected ten public tables'; end if;
 insert into public.categories(name,slug,is_active) values('H102 fixture','h102-'||suffix,true) returning id into c;
 insert into public.products(category_id,sku,name,slug,price_clp,status)
 values(c,'H102-'||suffix,'Fixture','h102-'||suffix,100,'draft') returning id into p;
 insert into auth.users(id,aud,role,email) values
 (u,'authenticated','authenticated','h102-'||u||'@example.invalid'),
 (u2,'authenticated','authenticated','h102-'||u2||'@example.invalid');
 insert into auth.sessions(id,user_id,aal) values(s,u,'aal2'),(s2,u2,'aal2');
 insert into public.profiles(id,display_name,role,is_active) values(u,'Fixture','editor',true),(u2,'Fixture 2','admin',true);
 claims:=jsonb_build_object('sub',u,'session_id',s,'aal','aal2','role','authenticated');
 claims2:=jsonb_build_object('sub',u2,'session_id',s2,'aal','aal2','role','authenticated');
 -- 01: no trusted claims / AAL1 denied even when harness uses DB owner.
 perform set_config('request.jwt.claims','{}',true);
 begin
  perform private.media_register(k,'add',p,null,null,digest,'image/jpeg','Fixture',0);
  raise exception 'UNEXPECTED_SUCCESS unauthenticated';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',(claims||'{"aal":"aal1"}'::jsonb)::text,true);
 begin
  perform private.media_register(k,'add',p,null,null,digest,'image/jpeg','Fixture',0);
  raise exception 'UNEXPECTED_SUCCESS aal1';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',claims::text,true);
 -- 02: exact replay returns same identity/path/hash; only one row.
 a:=private.media_register(k,'add',p,null,null,digest,'image/jpeg','Fixture',0);
 b:=private.media_register(k,'add',p,null,null,digest,'image/jpeg','Fixture',0);
 if (a.id,a.target_path,a.request_hash,a.image_id) is distinct from (b.id,b.target_path,b.request_hash,b.image_id)
  or (select count(*) from private.media_operations where principal_key='human:'||u::text and idempotency_key=k)<>1
  or a.status<>'PENDING' or a.validation_source<>'none' then raise exception 'Replay mismatch';end if;
 -- 03: changed relevant fields must fail with the exact conflict, not unrelated validation.
 begin
  perform private.media_register(k,'add',p,null,null,digest,'image/jpeg','Changed',0);
  raise exception 'UNEXPECTED_SUCCESS changed alt';
 exception when invalid_parameter_value then
  if sqlerrm<>'Idempotency conflict' then raise;end if;
 end;
 begin
  perform private.media_register(k,'add',p,null,null,repeat('b',64),'image/jpeg','Fixture',0);
  raise exception 'UNEXPECTED_SUCCESS changed bytes';
 exception when invalid_parameter_value then
  if sqlerrm<>'Idempotency conflict' then raise;end if;
 end;
 -- 04: principal-scoped idempotency; another actor gets its own operation, not the first.
 perform set_config('request.jwt.claims',claims2::text,true);
 b:=private.media_register(k,'add',p,null,null,digest,'image/jpeg','Fixture',0);
 if b.id=a.id or b.target_path=a.target_path or b.actor_id<>u2 then raise exception 'Principal isolation';end if;
 perform set_config('request.jwt.claims',claims::text,true);
 -- 05: editor cannot register unlink.
 begin
  perform private.media_register(k2,'unlink',p,a.image_id,a.target_path,null,null,null,null);
  raise exception 'UNEXPECTED_SUCCESS editor unlink';
 exception when insufficient_privilege then null; end;
 -- 06: first claim and sequential contention (not simultaneous connections).
 l:=private.media_claim(a.id,w1);
 if l.lease_owner is distinct from w1 or l.lease_version<>1 or l.state_version<>1 or l.attempt_count<>1 then raise exception 'Claim mismatch';end if;
 begin
  perform private.media_claim(a.id,w2);raise exception 'UNEXPECTED_SUCCESS second claim';
 exception when sqlstate 'PZ010' then null;end;
 -- 07: renew requires owner, fence and state; successful renew advances state.
 n:=private.media_renew(a.id,w1,l.lease_version,l.state_version);
 if n.state_version<>l.state_version+1 or n.lease_version<>l.lease_version then raise exception 'Renew mismatch';end if;
 begin
  perform private.media_renew(a.id,w2,n.lease_version,n.state_version);raise exception 'UNEXPECTED_SUCCESS wrong worker';
 exception when sqlstate 'PZ010' then null;end;
 begin
  perform private.media_renew(a.id,w1,n.lease_version-1,n.state_version);raise exception 'UNEXPECTED_SUCCESS wrong fence';
 exception when sqlstate 'PZ010' then null;end;
 begin
  perform private.media_mark_review(a.id,w1,n.lease_version,l.state_version);raise exception 'UNEXPECTED_SUCCESS stale state';
 exception when sqlstate 'PZ010' then null;end;
 -- 08: an active lease cannot be expired; ambiguity enters REVIEW_REQUIRED.
 begin
  perform private.media_expire_to_review(a.id);raise exception 'UNEXPECTED_SUCCESS active expiry';
 exception when sqlstate 'PZ010' then null;end;
 l:=private.media_mark_review(a.id,w1,n.lease_version,n.state_version);
 if l.status<>'REVIEW_REQUIRED' or l.lease_owner is not null or l.last_error_code<>'OUTCOME_UNKNOWN' then raise exception 'Review mismatch';end if;
 -- 09: test fixture forces expiration (owner-only setup, NOT production behavior).
 l:=private.media_claim(b.id,w2);
 update private.media_operations set lease_expires_at=clock_timestamp()-interval '1 second', state_version=state_version+1 where id=b.id;
 select * into l from private.media_operations where id=b.id;
 begin
  perform private.media_renew(b.id,w2,l.lease_version,l.state_version);raise exception 'UNEXPECTED_SUCCESS expired renew';
 exception when sqlstate 'PZ010' then null;end;
 n:=private.media_expire_to_review(b.id);
 if n.status<>'REVIEW_REQUIRED' or n.lease_version<>l.lease_version+1 or n.lease_owner is not null or n.last_error_code<>'LEASE_EXPIRED' then raise exception 'Expiry mismatch';end if;
 begin
  perform private.media_claim(b.id,w1);raise exception 'UNEXPECTED_SUCCESS reclaim uncertain';
 exception when sqlstate 'PZ010' then null;end;
 -- 10: phase gate rejects future states; verify constraint name.
 begin
  l:=private.media_register(k2,'add',p,null,null,digest,'image/jpeg','Gate fixture',1);
  update private.media_operations set status='DELETING',state_version=state_version+1 where id=l.id;
  raise exception 'UNEXPECTED_SUCCESS deleting';
 exception when check_violation then
  declare cn text; begin get stacked diagnostics cn=constraint_name;
   if cn<>'h102_phase_gate' then raise;end if;end;
 end;
 -- 11: direct privileges and RLS for all application roles.
 if not (select relrowsecurity from pg_class where oid='private.media_operations'::regclass) then raise exception 'RLS disabled';end if;
 foreach role_name in array array['anon','authenticated','service_role'] loop
  foreach privilege_name in array array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER'] loop
   if has_table_privilege(role_name,'private.media_operations',privilege_name) or has_table_privilege(role_name,'private.media_operation_events',privilege_name) then raise exception 'Unexpected table privilege % %',role_name,privilege_name;end if;
  end loop;
  for f in select oid,proname from pg_proc where pronamespace='private'::regnamespace and proname in
   ('media_register','media_claim','media_renew','media_mark_review','media_expire_to_review','media_guard_intent','media_capture_event','media_event_immutable') loop
   if has_function_privilege(role_name,f.oid,'EXECUTE') then raise exception 'Unexpected function privilege % %',role_name,f.proname;end if;
  end loop;
 end loop;
 -- 13: immutable intent, including when a valid state increment is supplied.
 l:=private.media_register(k2,'add',p,null,null,digest,'image/jpeg','Guard fixture',1);
 begin
  update private.media_operations set target_path='products/'||p::text||'/'||gen_random_uuid()::text||'.jpg',state_version=state_version+1 where id=l.id;
  raise exception 'UNEXPECTED_SUCCESS mutable target';
 exception when sqlstate 'PZ011' then null;end;
 begin
  update private.media_operations set request_hash=repeat('c',64),state_version=state_version+1 where id=l.id;
  raise exception 'UNEXPECTED_SUCCESS mutable hash';
 exception when sqlstate 'PZ011' then null;end;
 begin
  delete from private.media_operations where id=l.id;
  raise exception 'UNEXPECTED_SUCCESS intent delete';
 exception when sqlstate 'PZ011' then null;end;
 -- 14: event evidence, idempotent replay has no extra event, failed transition rollback.
 if (select count(*) from private.media_operation_events where operation_id=a.id)<>4
  or not exists(select 1 from private.media_operation_events where operation_id=a.id and event_kind='REGISTER' and new_state_version=0 and actor_id=u)
  or not exists(select 1 from private.media_operation_events where operation_id=a.id and event_kind='REVIEW' and new_status='REVIEW_REQUIRED' and reason_code='OUTCOME_UNKNOWN' and old_lease_owner=w1)
  or not exists(select 1 from private.media_operation_events where operation_id=b.id and event_kind='EXPIRE' and reason_code='LEASE_EXPIRED')
 then raise exception 'Event evidence mismatch';end if;
 begin
  perform private.media_claim(l.id,w1);
  raise exception using errcode='PZ099',message='Intentional test rollback';
 exception when sqlstate 'PZ099' then null;end;
 if (select count(*) from private.media_operation_events where operation_id=l.id)<>1
  or (select lease_owner from private.media_operations where id=l.id) is not null then raise exception 'Non-atomic event';end if;
 -- 15: event ledger cannot be changed, deleted or truncated by normal DML.
 begin
  update private.media_operation_events set reason_code='TAMPERED' where operation_id=l.id;
  raise exception 'UNEXPECTED_SUCCESS event update';
 exception when sqlstate 'PZ011' then null;end;
 begin
  delete from private.media_operation_events where operation_id=l.id;
  raise exception 'UNEXPECTED_SUCCESS event delete';
 exception when sqlstate 'PZ011' then null;end;
 begin
  truncate private.media_operation_events;
  raise exception 'UNEXPECTED_SUCCESS event truncate';
 exception when sqlstate 'PZ011' then null;end;
 -- 16: dedicated runtime roles are EXECUTE-only, not members of the executor.
 foreach role_name in array array['timeless_h102_request','timeless_h102_worker'] loop
  if pg_has_role(role_name,'timeless_h102_executor','MEMBER')
   or has_schema_privilege(role_name,'private','CREATE')
   or has_sequence_privilege(role_name,'private.media_operation_events_id_seq','USAGE')
   or has_sequence_privilege(role_name,'private.media_operation_events_id_seq','UPDATE')
   or has_sequence_privilege(role_name,'private.media_operation_events_id_seq','SELECT')
  then raise exception 'Runtime has excess privilege %',role_name;end if;
  foreach privilege_name in array array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER'] loop
   if has_table_privilege(role_name,'private.media_operations',privilege_name)
    or has_table_privilege(role_name,'private.media_operation_events',privilege_name)
   then raise exception 'Runtime direct table privilege % %',role_name,privilege_name;end if;
  end loop;
  foreach privilege_name in array array['SELECT','INSERT','UPDATE','REFERENCES'] loop
   if has_any_column_privilege(role_name,'private.media_operations',privilege_name)
    or has_any_column_privilege(role_name,'private.media_operation_events',privilege_name)
   then raise exception 'Runtime direct column privilege % %',role_name,privilege_name;end if;
  end loop;
  for f in select oid,proname from pg_proc where pronamespace='private'::regnamespace and proname in
   ('media_register','media_claim','media_renew','media_mark_review','media_expire_to_review','media_guard_intent','media_capture_event','media_event_immutable') loop
   if has_function_privilege(role_name,f.oid,'EXECUTE') is distinct from
    ((role_name='timeless_h102_request' and f.proname='media_register')
     or (role_name='timeless_h102_worker' and f.proname in ('media_claim','media_renew','media_mark_review','media_expire_to_review')))
   then raise exception 'Runtime function privilege mismatch % %',role_name,f.proname;end if;
  end loop;
 end loop;
 if exists(select 1 from pg_roles where rolname in ('timeless_h102_executor','timeless_h102_request','timeless_h102_worker')
  and (rolcanlogin or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolreplication))
 then raise exception 'Unexpected role attributes';end if;
 if has_table_privilege('timeless_h102_executor','private.media_operations','DELETE')
  or has_table_privilege('timeless_h102_executor','private.media_operations','TRUNCATE')
  or has_table_privilege('timeless_h102_executor','private.media_operation_events','UPDATE')
  or has_table_privilege('timeless_h102_executor','private.media_operation_events','DELETE')
  or has_table_privilege('timeless_h102_executor','private.media_operation_events','TRUNCATE')
  or has_column_privilege('timeless_h102_executor','private.media_operations','target_path','UPDATE')
 then raise exception 'Executor has excess privilege';end if;
 -- Validate exact owner, definer attribute and fixed search_path.
 if (select count(*) from pg_proc p join pg_roles r on r.oid=p.proowner
  where p.pronamespace='private'::regnamespace and p.proname in
   ('media_register','media_claim','media_renew','media_mark_review','media_expire_to_review')
   and r.rolname='timeless_h102_executor' and p.prosecdef
   and 'search_path=pg_catalog, pg_temp'=any(p.proconfig))<>5
 then raise exception 'Unexpected entrypoint owner or search_path';end if;
 -- Exercise actual restricted entrypoints, not just the ACL catalog.
 perform set_config('request.jwt.claims',claims::text,true);
 perform set_config('role','timeless_h102_request',true);
 begin
  perform 1 from private.media_operations;raise exception 'UNEXPECTED_SUCCESS direct read';
 exception when insufficient_privilege then null;end;
 n:=private.media_register(gen_random_uuid(),'add',p,null,null,digest,'image/jpeg','Role fixture',2);
 begin
  perform private.media_claim(n.id,w1);raise exception 'UNEXPECTED_SUCCESS request worker';
 exception when insufficient_privilege then null;end;
 perform set_config('role','postgres',true);
 perform set_config('request.jwt.claims','{}',true);
 perform set_config('role','timeless_h102_worker',true);
 begin
  perform 1 from private.media_operation_events;raise exception 'UNEXPECTED_SUCCESS event read';
 exception when insufficient_privilege then null;end;
 l:=private.media_claim(n.id,w1);
 l:=private.media_mark_review(n.id,w1,l.lease_version,l.state_version);
 if l.status<>'REVIEW_REQUIRED' then raise exception 'Worker entrypoint failed';end if;
 begin
  perform private.media_register(gen_random_uuid(),'add',p,null,null,digest,'image/jpeg','Forbidden',3);
  raise exception 'UNEXPECTED_SUCCESS worker register';
 exception when insufficient_privilege then null;end;
 perform set_config('role','postgres',true);
 if (select count(*) from private.media_operation_events where operation_id=n.id)<>3 then raise exception 'Role event evidence';end if;
 -- 12: no external object or reference mutation, ten public tables remain.
 if (select count(*) from storage.objects where bucket_id='catalog-media')<>objects_before
  or (select count(*) from public.product_images)<>refs_before
  or (select count(*) from pg_tables where schemaname='public')<>public_tables_before
 then raise exception 'Unexpected catalog side effect';end if;
 raise notice 'H102_DRAFT_REGRESSION_PASSED: 16 scenario groups; sequential, no Storage API';
end $$;
