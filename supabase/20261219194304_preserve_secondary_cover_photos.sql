create or replace function private.check_cover_slides() returns trigger language plpgsql set search_path to 'pg_catalog','pg_temp' as $$
declare path text; seen text[];
begin
 if new.hero_image_path is null then
  new.hero_extra_paths:='{}'::text[];
 end if;
 seen:=array[new.hero_image_path];
 foreach path in array new.hero_extra_paths loop
  if path is null or path !~ '^hero/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](webp|jpg)$' or path=any(seen)
    or not exists(select 1 from storage.objects o where o.bucket_id='site-media' and o.name=path)
  then raise exception using errcode='23514',message='Invalid cover slide'; end if;
  seen:=array_append(seen,path);
 end loop;
 return new;
end $$;
revoke all on function private.check_cover_slides() from public,anon,authenticated;
