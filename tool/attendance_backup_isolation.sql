-- Attendance records are private even from other upload administrators.
-- Business backup source tabs retain their existing shared-read behavior.
create function public.qrscan_backup_read_allowed(object_name text) returns boolean
language sql stable security definer set search_path='' as $$
 select auth.uid() is not null
   and coalesce(auth.jwt()->'app_metadata'->>'app_role','') in ('admin','viewer')
   and (split_part(object_name,'/',1)<>'attendance'
     or (split_part(object_name,'/',2)<>'' and lower(split_part(object_name,'/',2))=lower(auth.jwt()->>'email')))
$$;
revoke all on function public.qrscan_backup_read_allowed(text) from public,anon;
grant execute on function public.qrscan_backup_read_allowed(text) to authenticated;
drop policy "qrscan backups authenticated read" on storage.objects;
create policy "qrscan backups scoped read" on storage.objects for select to authenticated
 using(bucket_id='qrscan-backups' and public.qrscan_backup_read_allowed(name));
