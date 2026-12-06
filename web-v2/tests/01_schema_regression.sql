begin;
do $$
declare c uuid; p uuid; r text; t text;
begin
 insert into public.categories(name,slug) values('Test','test') returning id into c;
 insert into public.products(category_id,sku,name,slug,price_clp) values(c,'T1','Test','test',100) returning id into p;
 begin update public.products set stock=-1 where id=p; raise exception 'UNEXPECTED_SUCCESS stock'; exception when check_violation then null; end;
 begin update public.products set sale_price_clp=100 where id=p; raise exception 'UNEXPECTED_SUCCESS sale'; exception when check_violation then null; end;
 begin update public.products set price_clp=-1 where id=p; raise exception 'UNEXPECTED_SUCCESS price'; exception when check_violation then null; end;
 begin insert into public.products(category_id,sku,name,slug,price_clp) values(c,'T2','Test','test',100); raise exception 'UNEXPECTED_SUCCESS slug'; exception when unique_violation then null; end;
 begin insert into public.product_images(product_id,storage_path) values(gen_random_uuid(),'test.jpg'); raise exception 'UNEXPECTED_SUCCESS fk'; exception when foreign_key_violation then null; end;
 insert into public.product_images(product_id,storage_path) values(p,'one.jpg');
 begin insert into public.product_images(product_id,storage_path) values(p,'two.jpg'); raise exception 'UNEXPECTED_SUCCESS order'; exception when unique_violation then null; end;
 insert into public.legal_documents(document_type,version,title,body,status,published_at) values('terms',1,'Test','Test','published',now());
 begin insert into public.legal_documents(document_type,version,title,body,status,published_at) values('terms',2,'Test','Test','published',now()); raise exception 'UNEXPECTED_SUCCESS legal'; exception when unique_violation then null; end;
 insert into public.audit_logs(table_name,record_key,action) values('products',jsonb_build_object('id',p),'INSERT');
 begin delete from public.audit_logs; raise exception 'UNEXPECTED_SUCCESS audit'; exception when sqlstate 'PZ001' then null; end;
 foreach r in array array['anon','authenticated','service_role'] loop
 foreach t in array array['categories','products','product_images','collections','collection_products','site_settings','site_content','legal_documents','profiles','audit_logs'] loop
 if has_table_privilege(r,'public.'||t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE') then raise exception 'Unexpected ACL % %',r,t;end if;
 end loop;
 perform set_config('role',r,true);
 begin perform 1 from public.products; raise exception 'UNEXPECTED_SUCCESS read'; exception when insufficient_privilege then null;end;
 perform set_config('role','postgres',true);
 end loop;
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname=any(array['categories','products','product_images','collections','collection_products','site_settings','site_content','legal_documents','profiles','audit_logs']) and c.relrowsecurity)<>10 then raise exception 'RLS mismatch';end if;
end $$;
select 'CATALOG_SCHEMA_REVERSIBLE_PASSED' as result;
rollback;
