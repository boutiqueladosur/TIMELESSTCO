-- Read-only local CI snapshot, excludes volatile timestamps of the query itself.
select count(*),encode(sha256(convert_to(coalesce(string_agg(to_jsonb(m)::text,E'\n' order by id),''),'UTF8')),'hex') from private.media_operations m;
select count(*),encode(sha256(convert_to(coalesce(string_agg(to_jsonb(e)::text,E'\n' order by id),''),'UTF8')),'hex') from private.media_operation_events e;
