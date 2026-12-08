-- Run inside H10.3 draft BEGIN/ROLLBACK, disposable fixture DB only.
-- B labels denote partial coverage of the design matrix, not full certification.
do $$
declare p uuid; c uuid; i uuid; u uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
 a text; b text; d text; e text; f text; g text; h text;
 k private.media_keys; t timestamptz:=clock_timestamp(); before_rows jsonb;
 before_refs bigint; before_objects bigint; before_audit bigint; n integer;
begin
 insert into public.categories(name,slug,is_active) values('H103 fixture','h103-'||gen_random_uuid(),false) returning id into c;
 insert into public.products(category_id,sku,name,slug,price_clp,status)
 values(c,'H103-'||gen_random_uuid(),'Fixture','h103-'||gen_random_uuid(),100,'draft') returning id into p;
 a:='products/'||p||'/'||gen_random_uuid()||'.jpg';
 b:='products/'||p||'/'||gen_random_uuid()||'.jpg';
 d:='products/'||p||'/'||gen_random_uuid()||'.jpg';
 e:='products/'||p||'/'||gen_random_uuid()||'.jpg';
 f:='products/'||p||'/'||gen_random_uuid()||'.jpg';
 g:='products/'||p||'/'||gen_random_uuid()||'.jpg';
 h:='products/'||p||'/'||gen_random_uuid()||'.jpg';
 insert into private.media_keys(storage_path,product_id) values(a,p),(b,p);
 -- B04/B05 historical closed keys are synthetic fixtures, not real writer evidence.
 insert into private.media_keys(storage_path,product_id,gate,closed_at,cleanup_after,simulated_drain_at)
 values(d,p,'CLOSED',t-interval '49 hours',t-interval '25 hours',t-interval '49 hours'),
 (e,p,'CLOSED',t-interval '49 hours',t-interval '25 hours',null),
 (f,p,'CLOSED',t-interval '49 hours',t-interval '25 hours',t-interval '49 hours'),
 (g,p,'CLOSED',t-interval '49 hours',t-interval '25 hours',t-interval '49 hours');
 -- Simulated storage metadata only, no API or bytes.
 insert into storage.objects(bucket_id,name) values('catalog-media',a),('catalog-media',b),('catalog-media',d),('catalog-media',h);
 insert into public.product_images(product_id,storage_path) values(p,a) returning id into i;
 -- B01/B06: visible to owner but not published; cannot close as unreferenced.
 if private.h103_dry_run(a)<>'BLOCKED_REFERENCE' then raise exception 'B06 hidden reference missed';end if;
 begin
  perform private.h103_retire(a,null);raise exception 'UNEXPECTED_SUCCESS referenced retire';
 exception when sqlstate 'PZ012' then null;end;
 -- B03: rollback of retirement must preserve link, open gate, and catalog audit count.
 select count(*) into before_audit from public.audit_logs;
 begin
  perform private.h103_retire(a,i);raise exception using errcode='PZ099',message='fixture rollback';
 exception when sqlstate 'PZ099' then null;end;
 if not exists(select 1 from public.product_images where id=i and storage_path=a)
  or (select gate from private.media_keys where storage_path=a)<>'OPEN'
  or (select count(*) from public.audit_logs)<>before_audit then raise exception 'B03 rollback mismatch';end if;
 -- B07: bypass delete/cascade and path update rejected if old key is not retired.
 begin
  delete from public.product_images where id=i;raise exception 'UNEXPECTED_SUCCESS direct unlink';
 exception when sqlstate 'PZ012' then null;end;
 begin
  update public.product_images set storage_path=b where id=i;raise exception 'UNEXPECTED_SUCCESS direct replace';
 exception when sqlstate 'PZ012' then null;end;
 begin
  delete from public.products where id=p;raise exception 'UNEXPECTED_SUCCESS cascade';
 exception when sqlstate 'PZ012' then null;end;
 -- B02: successful fixture retirement closes gate and unlinks atomically.
 k:=private.h103_retire(a,i);
 if k.gate<>'CLOSED' or k.cleanup_after<k.closed_at+interval '24 hours'
  or exists(select 1 from public.product_images where id=i) then raise exception 'B02 retirement mismatch';end if;
 if private.h103_dry_run(a)<>'BLOCKED_GRACE' then raise exception 'B04 grace missing';end if;
 begin
  insert into public.product_images(product_id,storage_path) values(p,a);raise exception 'UNEXPECTED_SUCCESS closed insert';
 exception when sqlstate 'PZ012' then null;end;
 insert into public.product_images(product_id,storage_path) values(p,b) returning id into i;
 begin
  insert into public.product_images(product_id,storage_path,sort_order) values(p,h,1);raise exception 'UNEXPECTED_SUCCESS unknown path';
 exception when sqlstate 'PZ012' then null;end;
 -- B09: permanent tombstone cannot reopen, be removed, or be replaced.
 begin
  update private.media_keys set gate='OPEN',closed_at=null,cleanup_after=null,gate_version=gate_version+1 where storage_path=a;
  raise exception 'UNEXPECTED_SUCCESS reopen';
 exception when sqlstate 'PZ012' then null;end;
 begin
  delete from private.media_keys where storage_path=a;raise exception 'UNEXPECTED_SUCCESS tombstone delete';
 exception when sqlstate 'PZ012' then null;end;
 begin
  insert into private.media_keys(storage_path,product_id) values(a,p);raise exception 'UNEXPECTED_SUCCESS duplicate';
 exception when unique_violation then null;end;
 begin
  update private.media_keys set cleanup_after=cleanup_after-interval '1 hour',gate_version=gate_version+1 where storage_path=a;
  raise exception 'UNEXPECTED_SUCCESS shorten grace';
 exception when sqlstate 'PZ012' then null;end;
 -- B05: pending and uncertain operation both block even with expired lease.
 insert into private.media_operations(principal_key,actor_id,idempotency_key,request_hash,operation_type,product_id,image_id,target_path,requested_sha256,requested_mime,requested_alt,requested_sort_order)
 values('human:'||u,u,gen_random_uuid(),repeat('a',64),'add',p,gen_random_uuid(),f,repeat('b',64),'image/jpeg','Fixture',0);
 insert into private.media_operations(principal_key,actor_id,idempotency_key,request_hash,operation_type,status,product_id,image_id,target_path,requested_sha256,requested_mime,requested_alt,requested_sort_order)
 values('human:'||u,u,gen_random_uuid(),repeat('a',64),'add','REVIEW_REQUIRED',p,gen_random_uuid(),g,repeat('b',64),'image/jpeg','Fixture',0);
 if private.h103_dry_run(f)<>'BLOCKED_WRITER' or private.h103_dry_run(g)<>'BLOCKED_WRITER'
  or private.h103_dry_run(e)<>'BLOCKED_DRAIN_UNKNOWN' then raise exception 'B05 writer evidence mismatch';end if;
 -- B10: authenticated admin cannot use old upload/delete policies or direct image DML.
 insert into auth.users(id,aud,role,email) values(u,'authenticated','authenticated','h103-'||u||'@example.invalid');
 insert into auth.sessions(id,user_id,aal) values(s,u,'aal2');
 insert into public.profiles(id,display_name,role,is_active) values(u,'H103','admin',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'aal','aal2','role','authenticated')::text,true);
 perform set_config('role','authenticated',true);
 begin
  insert into storage.objects(bucket_id,name) values('catalog-media','products/'||p||'/'||gen_random_uuid()||'.jpg');
  raise exception 'UNEXPECTED_SUCCESS direct upload';
 exception when insufficient_privilege then null;end;
 delete from storage.objects where bucket_id='catalog-media' and name=d;
 get diagnostics n=row_count;if n<>0 then raise exception 'Direct remove bypass';end if;
 begin
  delete from public.product_images where id=i;raise exception 'UNEXPECTED_SUCCESS catalog delete';
 exception when insufficient_privilege then null;end;
 begin
  perform private.h103_dry_run(d);raise exception 'UNEXPECTED_SUCCESS direct dry run';
 exception when insufficient_privilege then null;end;
 perform set_config('role','postgres',true);
 if not exists(select 1 from storage.objects where name=d) then raise exception 'Metadata removed';end if;
 -- B11: simulation output is not authority and no rows/events change.
 select jsonb_agg(to_jsonb(m) order by storage_path) into before_rows from private.media_keys m;
 select count(*) into before_refs from public.product_images;
 select count(*) into before_objects from storage.objects;
 select count(*) into before_audit from private.media_operation_events;
 if private.h103_dry_run(d)<>'ELIGIBLE_SIMULATION_ONLY' or private.h103_dry_run('unknown')<>'BLOCKED_UNKNOWN_KEY' then raise exception 'B11 dry run mismatch';end if;
 if (select jsonb_agg(to_jsonb(m) order by storage_path) from private.media_keys m) is distinct from before_rows
  or (select count(*) from public.product_images)<>before_refs or (select count(*) from storage.objects)<>before_objects
  or (select count(*) from private.media_operation_events)<>before_audit then raise exception 'B11 dry run mutated data';end if;
 if (select count(*) from pg_tables where schemaname='public')<>10 then raise exception 'Public count changed';end if;
 raise notice 'H103_BARRIER_FIXTURE_PASSED: sequential guard, rollback, grace, writers, hidden refs, ACL, dry run; partial B01-B11';
end $$;

-- Integrated unlink/child/audit fixture; all within the enclosing rollback.
do $$
declare u uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); w uuid:=gen_random_uuid();
 c uuid; p uuid; i uuid; a text; parent private.media_operations;
 lease private.media_operations; child private.media_operations; replay private.media_operations;
 k private.media_keys; before_events bigint; before_audit bigint; before_count bigint;
begin
 perform set_config('request.jwt.claims','{}',true);
 insert into auth.users(id,aud,role,email) values(u,'authenticated','authenticated','h103-integrated-'||u||'@example.invalid');
 insert into auth.sessions(id,user_id,aal) values(s,u,'aal2');
 insert into public.profiles(id,display_name,role,is_active) values(u,'H103 integrated','admin',true);
 insert into public.categories(name,slug,is_active) values('Integrated','h103-int-'||gen_random_uuid(),false) returning id into c;
 insert into public.products(category_id,sku,name,slug,price_clp,status)
 values(c,'H103-INT-'||gen_random_uuid(),'Fixture','h103-int-'||gen_random_uuid(),100,'draft') returning id into p;
 a:='products/'||p||'/'||gen_random_uuid()||'.jpg';
 insert into private.media_keys(storage_path,product_id) values(a,p);
 insert into storage.objects(bucket_id,name) values('catalog-media',a);
 insert into public.product_images(product_id,storage_path) values(p,a) returning id into i;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'session_id',s,'aal','aal2','role','authenticated')::text,true);
 parent:=private.media_register(gen_random_uuid(),'unlink',p,i,a,null,null,null,null);
 lease:=private.media_claim(parent.id,w);
 select count(*) into before_events from private.media_operation_events;
 select count(*) into before_audit from public.audit_logs;
 select count(*) into before_count from private.media_operations;
 begin
  perform private.h103_retire_intent(parent.id,w,lease.lease_version,lease.state_version-1);
  raise exception 'UNEXPECTED_SUCCESS stale unlink';
 exception when sqlstate 'PZ010' then null;end;
 begin
  perform private.h103_retire_intent(parent.id,w,lease.lease_version,lease.state_version);
  raise exception using errcode='PZ099',message='force integrated retirement rollback';
 exception when sqlstate 'PZ099' then null;end;
 if (select gate from private.media_keys where storage_path=a)<>'OPEN'
  or not exists(select 1 from public.product_images where id=i and storage_path=a)
  or (select count(*) from private.media_operations)<>before_count
  or (select count(*) from private.media_operation_events)<>before_events
  or (select count(*) from public.audit_logs)<>before_audit
  or (select status from private.media_operations where id=parent.id)<>'PENDING'
 then raise exception 'B03 integrated rollback mismatch';end if;
 child:=private.h103_retire_intent(parent.id,w,lease.lease_version,lease.state_version);
 select * into strict k from private.media_keys where storage_path=a;
 if child.status<>'RETIRED' or child.parent_operation_id<>parent.id or child.actor_id<>u
  or child.image_id<>i or child.product_id<>p or child.target_path<>a
  or child.cleanup_after is distinct from k.cleanup_after or k.gate<>'CLOSED'
  or k.cleanup_after<k.closed_at+interval '24 hours'
  or exists(select 1 from public.product_images where id=i)
  or (select status from private.media_operations where id=parent.id)<>'UNLINKED'
  or (select count(*) from private.media_operation_events)<>before_events+2
  or not exists(select 1 from private.media_operation_events where operation_id=child.id and event_kind='REGISTER' and new_status='RETIRED')
  or not exists(select 1 from private.media_operation_events where operation_id=parent.id and old_status='PENDING' and new_status='UNLINKED')
  or (select count(*) from public.audit_logs)<>before_audit+1
 then raise exception 'Integrated retirement mismatch';end if;
 replay:=private.h103_retire_intent(parent.id,w,lease.lease_version,lease.state_version);
 if replay.id<>child.id or (select count(*) from private.media_operation_events)<>before_events+2
  or (select count(*) from private.media_operations)<>before_count+1 then raise exception 'Replay duplicated child or audit';end if;
 begin
  perform private.h103_quarantine(child.id);raise exception 'UNEXPECTED_SUCCESS unverified drain';
 exception when sqlstate 'PZ012' then null;end;
 -- TEST ONLY: synthetic drain at closure, not evidence of real writer cessation.
 update private.media_keys set simulated_drain_at=closed_at,gate_version=gate_version+1,updated_at=clock_timestamp() where storage_path=a;
 child:=private.h103_quarantine(child.id);
 if child.status<>'QUARANTINED' or private.h103_dry_run(a)<>'BLOCKED_GRACE'
  or not exists(select 1 from private.media_operation_events where operation_id=child.id and old_status='RETIRED' and new_status='QUARANTINED')
  or (select count(*) from private.media_operation_events)<>before_events+3
 then raise exception 'Quarantine or event mismatch';end if;
 begin
  update private.media_operations set status='DELETING',state_version=state_version+1 where id=child.id;
  raise exception 'UNEXPECTED_SUCCESS deleting';
 exception when sqlstate 'PZ011' then null;end;
 if not exists(select 1 from storage.objects where name=a and bucket_id='catalog-media') then raise exception 'Storage fixture removed';end if;
 if has_function_privilege('authenticated','private.h103_retire_intent(uuid,uuid,bigint,bigint)','EXECUTE')
  or has_function_privilege('timeless_h102_worker','private.h103_quarantine(uuid)','EXECUTE')
 then raise exception 'Unexpected runtime grant';end if;
 raise notice 'H103_INTEGRATED_UNLINK_PASSED: atomic parent/child/key/reference/events, rollback, replay, stale fence, synthetic quarantine; deletion prohibited';
end $$;
