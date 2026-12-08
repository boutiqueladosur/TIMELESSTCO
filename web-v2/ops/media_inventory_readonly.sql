-- H10 / read-only inventory. Run ONLY on TIMELESS-WEB-V2 with a trusted
-- database administrator who can see all references; never from a public client.
-- 24h is an initial reporting threshold, not authorization to delete.
-- Metadata only: does not prove the underlying bytes exist.
-- No DELETE, UPDATE, DDL, or storage metadata mutation.
with refs as (
  select storage_path from public.product_images
), objs as (
  select name, created_at from storage.objects where bucket_id='catalog-media'
)
select
  (select count(*) from objs) as objects,
  (select count(*) from refs) as references,
  (select count(*) from objs o where not exists(
    select 1 from refs r where r.storage_path=o.name
  ) and o.created_at<=now()-interval '24 hours') as candidates_over_24h,
  (select count(*) from objs o where not exists(
    select 1 from refs r where r.storage_path=o.name
  ) and (o.created_at is null or o.created_at>now()-interval '24 hours')) as unreferenced_recent_or_unknown,
  (select count(*) from refs r where not exists(
    select 1 from objs o where o.name=r.storage_path
  )) as missing_object_metadata;
-- Report only. Do not use this snapshot as a deletion list.
