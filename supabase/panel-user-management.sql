-- TIMELESS TCO: ya aplicado en Supabase mediante migraciones.

create function private.panel_list_users()
returns jsonb language plpgsql stable security definer
set search_path = pg_catalog, pg_temp as $fn$
begin
 if private.web_admin_role() is distinct from 'super_admin'::public.admin_role then
   raise exception using errcode='42501', message='Acceso denegado';
 end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
   'id',p.id,'email',u.email,'name',p.display_name,'role',p.role,'active',p.is_active
 ) order by p.created_at, p.id)
 from public.profiles p join auth.users u on u.id=p.id), '[]'::jsonb);
end $fn$;

CREATE OR REPLACE FUNCTION private.panel_set_user(p_user_id uuid, p_email text, p_name text, p_role text, p_active boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
declare v_id uuid; v_count bigint; v_old public.profiles%rowtype; v_name text;
begin
 perform pg_advisory_xact_lock(hashtextextended('timeless:panel-user-management',0));
 if private.web_admin_role() is distinct from 'super_admin'::public.admin_role then
   raise exception using errcode='42501', message='Acceso denegado';
 end if;
 if p_name is null or length(btrim(p_name)) not between 1 and 120
    or p_name ~ '[[:cntrl:]]'
    or p_role is null or p_role not in ('super_admin','admin','editor') or p_active is null then
   raise exception using errcode='22023', message='Datos de usuario inválidos';
 end if;
 v_name:=regexp_replace(btrim(p_name),' +',' ','g');
 if p_user_id is null then
   if p_role not in ('admin','editor') then
     raise exception using errcode='22023', message='Rol inicial inválido';
   end if;
   if p_email is null or length(btrim(p_email)) > 254 or
      btrim(p_email) !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
     raise exception using errcode='22023', message='Correo inválido';
   end if;
   select count(*) into v_count from auth.users u where lower(u.email)=lower(btrim(p_email));
   if v_count=0 then return jsonb_build_object('found',false); end if;
   if v_count<>1 then raise exception using errcode='PT409', message='Correo ambiguo'; end if;
   select u.id into v_id from auth.users u where lower(u.email)=lower(btrim(p_email));
   if v_id=auth.uid() then raise exception using errcode='PT403', message='No puedes modificar tu propia cuenta'; end if;
   if exists(select 1 from public.profiles p where p.id=v_id) then
     raise exception using errcode='PT409', message='La cuenta ya tiene un perfil. Edítalo desde la lista';
   end if;
   insert into public.profiles(id,display_name,role,is_active)
   values(v_id,v_name,p_role::public.admin_role,p_active);
 else
   v_id:=p_user_id;
   if v_id=auth.uid() then raise exception using errcode='PT403', message='No puedes modificar tu propia cuenta'; end if;
   select * into v_old from public.profiles p where p.id=v_id for update;
   if not found then raise exception using errcode='PT404', message='Perfil inexistente'; end if;
   -- El correo pertenece a Auth y no se modifica desde este panel.
   if p_email is not null and btrim(p_email)='' then
     raise exception using errcode='22023', message='Omite el correo o indica el correo actual';
   end if;
   if p_email is not null and not exists (
     select 1 from auth.users u
     where u.id=v_id and lower(u.email)=lower(btrim(p_email))
   ) then
     raise exception using errcode='22023', message='El correo no coincide con la cuenta de Auth';
   end if;
   if v_old.role='super_admin' and v_old.is_active and (p_role<>'super_admin' or not p_active) then
     select count(*) into v_count from public.profiles p where p.role='super_admin' and p.is_active;
     if v_count<=1 then raise exception using errcode='PT409', message='Debe quedar un Super Admin activo'; end if;
   end if;
   update public.profiles set display_name=v_name,role=p_role::public.admin_role,is_active=p_active
   where id=v_id;
 end if;
 return jsonb_build_object('found',true,'id',v_id);
end $function$
;


create function public.panel_list_users()
returns jsonb language sql stable security invoker set search_path=pg_catalog,pg_temp
as $fn$ select private.panel_list_users() $fn$;
create function public.panel_set_user(p_user_id uuid,p_email text,p_name text,p_role text,p_active boolean)
returns jsonb language sql volatile security invoker set search_path=pg_catalog,pg_temp
as $fn$ select private.panel_set_user(p_user_id,p_email,p_name,p_role,p_active) $fn$;
revoke all on function private.panel_list_users(), private.panel_set_user(uuid,text,text,text,boolean),
 public.panel_list_users(), public.panel_set_user(uuid,text,text,text,boolean) from public, anon;
grant execute on function private.panel_list_users(), private.panel_set_user(uuid,text,text,text,boolean),
 public.panel_list_users(), public.panel_set_user(uuid,text,text,text,boolean) to authenticated;

create function private.guard_editor_product_status()
returns trigger language plpgsql security definer
set search_path=pg_catalog,pg_temp as $fn$
begin
 if private.web_admin_role() = 'editor'::public.admin_role then
   if tg_op='INSERT' then
     if new.status <> 'draft'::public.content_status then
       raise exception using errcode='42501',message='El editor solo puede crear borradores';
     end if;
   elsif new.status is distinct from old.status then
     raise exception using errcode='42501',message='El editor no puede cambiar el estado';
   end if;
 end if;
 return new;
end $fn$;
revoke all on function private.guard_editor_product_status() from public,anon,authenticated;
create trigger guard_editor_product_status before insert or update on public.products
for each row execute function private.guard_editor_product_status();