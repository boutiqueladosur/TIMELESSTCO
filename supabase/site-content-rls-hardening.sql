-- TIMELESS TCO. Aplicado en Supabase como restrict_visual_content_policies.
drop policy visual_rpc_only_insert on public.site_content;
drop policy visual_rpc_only_update on public.site_content;
drop policy visual_rpc_only_delete on public.site_content;

create policy visual_rpc_only_insert on public.site_content
as restrictive for insert to authenticated
with check (section_key <> 'visual-editor-v1'::text);

create policy visual_rpc_only_update on public.site_content
as restrictive for update to authenticated
using (section_key <> 'visual-editor-v1'::text)
with check (section_key <> 'visual-editor-v1'::text);

create policy visual_rpc_only_delete on public.site_content
as restrictive for delete to authenticated
using (section_key <> 'visual-editor-v1'::text);
