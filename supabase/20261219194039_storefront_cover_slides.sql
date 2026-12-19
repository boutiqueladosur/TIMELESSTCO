alter table public.site_settings add column hero_extra_paths text[] not null default '{}'::text[],
 add constraint hero_extra_paths_count check (cardinality(hero_extra_paths)<=2 and (cardinality(hero_extra_paths)=0 or (hero_image_path is not null and array_ndims(hero_extra_paths)=1)));
create function private.check_cover_slides() returns trigger language plpgsql set search_path to 'pg_catalog','pg_temp' as $$
declare path text; seen text[];
begin
 if tg_op='UPDATE' and new.hero_image_path is distinct from old.hero_image_path and new.hero_extra_paths is not distinct from old.hero_extra_paths then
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
create trigger check_cover_slides before insert or update of hero_image_path,hero_extra_paths on public.site_settings for each row execute function private.check_cover_slides();
create policy site_media_active_slides_read on storage.objects for select to anon,authenticated
 using (bucket_id='site-media' and exists (select 1 from public.site_settings s where s.id=1 and objects.name=any(s.hero_extra_paths)));