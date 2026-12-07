insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('catalog-media','catalog-media',false,2097152,array['image/jpeg','image/png','image/webp']);
alter table public.product_images add constraint catalog_product_image_path check(storage_path ~ ('^products/'||product_id::text||'/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|webp|png)$'));
create policy catalog_media_public_read on storage.objects for select to anon,authenticated using(bucket_id='catalog-media' and exists(select 1 from public.product_images i join public.products p on p.id=i.product_id join public.categories c on c.id=p.category_id where i.storage_path=storage.objects.name and p.status='published' and c.is_active));
create policy catalog_media_staff_read on storage.objects for select to authenticated using(bucket_id='catalog-media' and (select private.web_admin_role()) in ('super_admin','admin','editor'));
create policy catalog_media_staff_upload on storage.objects for insert to authenticated with check(bucket_id='catalog-media' and (select private.web_admin_role()) in ('super_admin','admin','editor') and name ~ '^products/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|jpeg|webp|png)$' and exists(select 1 from public.products p where p.id::text=split_part(storage.objects.name,'/',2)));
create policy catalog_media_admin_remove on storage.objects for delete to authenticated using(bucket_id='catalog-media' and (select private.web_admin_role()) in ('super_admin','admin') and not exists(select 1 from public.product_images i where i.storage_path=storage.objects.name));
-- No UPDATE policy: immutable object keys, replace by upload then switch reference; remove unreferenced old object via Storage API.
create function private.check_catalog_image_object() returns trigger language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
begin
 if not exists(select 1 from storage.objects o where o.bucket_id='catalog-media' and o.name=new.storage_path) then raise exception using errcode='PZ003',message='Upload file through Storage before linking it';end if;
 return new;
end $$;
revoke all on function private.check_catalog_image_object() from public,anon,authenticated,service_role;
create trigger catalog_image_exists before insert or update of storage_path,product_id on public.product_images for each row execute function private.check_catalog_image_object();
