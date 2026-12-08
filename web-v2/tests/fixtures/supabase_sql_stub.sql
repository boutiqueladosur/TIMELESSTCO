-- TEST ONLY. Not Supabase Auth or Storage; no token signing, API or real bytes.
-- Fresh disposable database, executed by postgres.
do $$ begin
 if current_database() not like 'h102_disposable_%' then
  raise exception 'Refuse non-disposable database';
 end if;
end $$;
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema auth;
create schema storage;
create table auth.users(id uuid primary key,aud text,role text,email text);
create table auth.sessions(id uuid primary key,user_id uuid not null references auth.users(id),aal text,not_after timestamptz);
create function auth.jwt() returns jsonb language sql stable set search_path=pg_catalog,pg_temp as $$
 select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb
$$;
create function auth.uid() returns uuid language sql stable set search_path=pg_catalog,pg_temp as $$
 select nullif(auth.jwt()->>'sub','')::uuid
$$;
grant usage on schema auth to anon,authenticated,service_role;
grant execute on function auth.uid(),auth.jwt() to public;
create table storage.buckets(id text primary key,name text not null,public boolean not null default false,file_size_limit bigint,allowed_mime_types text[]);
create table storage.objects(id uuid primary key default gen_random_uuid(),bucket_id text references storage.buckets(id),name text not null,created_at timestamptz default now(),unique(bucket_id,name));
alter table storage.objects enable row level security;
grant usage on schema storage to anon,authenticated,service_role;
grant select on storage.objects to anon,authenticated;
grant insert,delete on storage.objects to authenticated;
