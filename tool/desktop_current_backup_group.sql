-- Read-only desktop catalog extension. Identity comes only from auth.uid().
-- Keep the original catalog RPC unchanged for existing mobile clients.
create function public.qrscan_list_backups_desktop(per_account_limit integer default 5)
returns table(object_path text,file_name text,created_at timestamptz,size_bytes bigint,is_current_account boolean)
language sql stable security definer set search_path='' as $$
 select b.object_path,b.file_name,b.created_at,b.size_bytes,
   exists(select 1 from public.qrscan_backup_profiles p
     where p.user_id=auth.uid() and b.object_path like 'accounts/'||p.backup_id||'/%')
 from public.qrscan_list_backups(per_account_limit) b
 order by b.created_at desc,b.object_path desc
$$;
revoke all on function public.qrscan_list_backups_desktop(integer) from public,anon;
grant execute on function public.qrscan_list_backups_desktop(integer) to authenticated;
