-- Independent hero image; the catalogue bucket and policies remain unchanged.
alter table public.site_settings add column hero_image_path text;
alter table public.site_settings add constraint site_settings_hero_image_path_check
 check (hero_image_path is null or hero_image_path ~ '^hero/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](webp|jpg)$');
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('site-media','site-media',false,2097152,array['image/webp','image/jpeg']);
create policy site_media_published_cover_read on storage.objects for select to anon,authenticated
 using (bucket_id='site-media' and exists (
 select 1 from public.site_settings s where s.id=1 and s.hero_image_path=objects.name));
create policy site_media_admin_read on storage.objects for select to authenticated
 using (bucket_id='site-media' and (select private.web_admin_role()) in ('super_admin','admin'));
create policy site_media_admin_upload on storage.objects for insert to authenticated
 with check (bucket_id='site-media' and (select private.web_admin_role()) in ('super_admin','admin')
 and name ~ '^hero/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](webp|jpg)$');
-- Existing administrator-only site_settings RLS also protects this field.
-- No storage UPDATE/DELETE policy: replacement uses a new immutable path.
create function private.check_hero_image_path() returns trigger
 language plpgsql set search_path to 'pg_catalog','pg_temp' as $$
begin
 if tg_op='UPDATE' then
  if new.hero_image_path is not distinct from old.hero_image_path then return new; end if;
 end if;
 if new.hero_image_path is not null and not exists (
  select 1 from storage.objects o where o.bucket_id='site-media' and o.name=new.hero_image_path
 ) then raise exception using errcode='23514',message='Hero image must be uploaded before publication'; end if;
 return new;
end $$;
revoke all on function private.check_hero_image_path() from public,anon,authenticated;
create trigger check_hero_image_path before insert or update of hero_image_path on public.site_settings
 for each row execute function private.check_hero_image_path();
