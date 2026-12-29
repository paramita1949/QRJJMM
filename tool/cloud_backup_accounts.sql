-- Additive migration: preserve existing shared backup bytes and paths.
create table public.qrscan_backup_profiles (
  backup_id text primary key default upper(substr(replace(gen_random_uuid()::text,'-',''),1,12)),
  user_id uuid unique references auth.users(id) on delete set null
);
create table public.qrscan_backup_counters (
  backup_id text references public.qrscan_backup_profiles(backup_id),
  backup_day date not null, sequence integer not null,
  primary key (backup_id,backup_day)
);
create table public.qrscan_backup_reservations (
  object_path text primary key,
  backup_id text not null references public.qrscan_backup_profiles(backup_id),
  backup_day date not null, sequence integer not null,
  created_at timestamptz not null default now()
);
alter table public.qrscan_backup_profiles enable row level security;
alter table public.qrscan_backup_counters enable row level security;
alter table public.qrscan_backup_reservations enable row level security;
revoke all on public.qrscan_backup_profiles,public.qrscan_backup_counters,public.qrscan_backup_reservations from anon,authenticated;

create function public.qrscan_reserve_backup() returns jsonb
language plpgsql security definer set search_path='' as $$
declare bid text; seq integer; day date := (now() at time zone 'Asia/Shanghai')::date; path text;
begin
  if auth.uid() is null or coalesce(auth.jwt()->'app_metadata'->>'app_role','') <> 'admin' then
    raise insufficient_privilege using message='当前账号没有上传权限';
  end if;
  insert into public.qrscan_backup_profiles(user_id) values(auth.uid()) on conflict(user_id) do nothing;
  select backup_id into bid from public.qrscan_backup_profiles where user_id=auth.uid();
  insert into public.qrscan_backup_counters(backup_id,backup_day,sequence) values(bid,day,1)
    on conflict(backup_id,backup_day) do update set sequence=public.qrscan_backup_counters.sequence+1
    returning sequence into seq;
  path := 'accounts/'||bid||'/'||to_char(day,'YYYY.MM.DD')||'/'||lpad(seq::text,6,'0')||'.jiemei';
  insert into public.qrscan_backup_reservations(object_path,backup_id,backup_day,sequence) values(path,bid,day,seq);
  return jsonb_build_object('object_path',path);
end $$;
revoke all on function public.qrscan_reserve_backup() from public,anon;
grant execute on function public.qrscan_reserve_backup() to authenticated;

create function public.qrscan_backup_write_allowed(object_name text) returns boolean
language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and coalesce(auth.jwt()->'app_metadata'->>'app_role','') in ('admin','viewer') and (
   exists(select 1 from public.qrscan_backup_reservations r join public.qrscan_backup_profiles p using(backup_id)
     where r.object_path=object_name and p.user_id=auth.uid())
   or (split_part(object_name,'/',1)='attendance' and lower(split_part(object_name,'/',2))=lower(auth.jwt()->>'email'))
 )
$$;
revoke all on function public.qrscan_backup_write_allowed(text) from public,anon;
grant execute on function public.qrscan_backup_write_allowed(text) to authenticated;

create function public.qrscan_list_backups(per_account_limit integer default 5)
returns table(object_path text,file_name text,created_at timestamptz,size_bytes bigint)
language sql stable security definer set search_path='' as $$
 with entries as (
   select o.name, o.created_at, (o.metadata->>'size')::bigint size,
     r.backup_id grp, r.backup_id||' '||to_char(r.backup_day,'YYYY.MM.DD')||' '||r.sequence::text label
   from storage.objects o join public.qrscan_backup_reservations r on r.object_path=o.name
   where o.bucket_id='qrscan-backups'
   union all
   select o.name,o.created_at,(o.metadata->>'size')::bigint,'历史共享',
     '历史共享 '||to_char(o.created_at at time zone 'Asia/Shanghai','YYYY.MM.DD')||' '||
     row_number() over(partition by (o.created_at at time zone 'Asia/Shanghai')::date order by o.created_at,o.name)::text
   from storage.objects o where o.bucket_id='qrscan-backups' and
    (o.name like 'history/%' or (o.name='latest/jiemei-backup.jiemei' and not exists(select 1 from storage.objects h where h.bucket_id=o.bucket_id and h.name like 'history/%')))
 ), ranked as (select *,row_number() over(partition by grp order by created_at desc,name desc) rn from entries)
 select name,label,created_at,size from ranked
 where auth.uid() is not null and coalesce(auth.jwt()->'app_metadata'->>'app_role','') in ('admin','viewer')
   and rn<=greatest(1,least(per_account_limit,100)) order by created_at desc,name desc
$$;
revoke all on function public.qrscan_list_backups(integer) from public,anon;
grant execute on function public.qrscan_list_backups(integer) to authenticated;

-- Old clients cannot keep overwriting the shared latest/history directories.
drop policy "qrscan backups admin insert" on storage.objects;
drop policy "qrscan backups admin update" on storage.objects;
drop policy "qrscan backups admin delete" on storage.objects;
create policy "qrscan per-account insert" on storage.objects for insert to authenticated
 with check(bucket_id='qrscan-backups' and public.qrscan_backup_write_allowed(name));
create policy "qrscan attendance update" on storage.objects for update to authenticated
 using(bucket_id='qrscan-backups' and name like 'attendance/%' and public.qrscan_backup_write_allowed(name))
 with check(bucket_id='qrscan-backups' and name like 'attendance/%' and public.qrscan_backup_write_allowed(name));
-- No client delete policy: old clients cannot erase history.
