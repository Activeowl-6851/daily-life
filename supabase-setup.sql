-- =====================================================================
-- 我的日常 · 多人版 · Supabase 数据库设置
-- 用法：Supabase 控制台 → SQL Editor → New query → 整段贴上 → Run
-- 可以重复执行（不会出错，也不会删掉资料）
-- =====================================================================

-- ---------- 1. 资料表 ----------
create table if not exists public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  name        text not null default '' check (char_length(name) <= 30),
  avatar      text not null default '🙂' check (char_length(avatar) <= 8),
  friend_code text not null unique default upper(substr(md5(gen_random_uuid()::text), 1, 8)),
  created_at  timestamptz not null default now()
);

create table if not exists public.circles (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(name) between 1 and 30),
  invite_code text not null unique default upper(substr(md5(gen_random_uuid()::text), 1, 8)),
  owner_id    uuid not null references public.profiles(id) on delete cascade,
  created_at  timestamptz not null default now()
);

create table if not exists public.circle_members (
  circle_id uuid not null references public.circles(id) on delete cascade,
  user_id   uuid not null references public.profiles(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (circle_id, user_id)
);

create table if not exists public.friendships (
  requester  uuid not null references public.profiles(id) on delete cascade,
  addressee  uuid not null references public.profiles(id) on delete cascade,
  status     text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at timestamptz not null default now(),
  primary key (requester, addressee),
  check (requester <> addressee)
);

create table if not exists public.entries (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  ts         timestamptz not null default now(),
  text       text not null default '' check (char_length(text) <= 5000),
  mood       text not null default '' check (char_length(mood) <= 8),
  visibility text not null default 'friends' check (visibility in ('private', 'friends', 'circle', 'public')),
  circle_id  uuid references public.circles(id) on delete set null,
  items      jsonb not null default '[]'::jsonb check (jsonb_typeof(items) = 'array'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists entries_ts_idx        on public.entries (ts desc);
create index if not exists entries_user_ts_idx   on public.entries (user_id, ts desc);
create index if not exists entries_circle_ts_idx on public.entries (circle_id, ts desc);
create index if not exists entries_vis_ts_idx    on public.entries (visibility, ts desc);
create index if not exists friendships_addr_idx  on public.friendships (addressee);
create index if not exists members_user_idx      on public.circle_members (user_id);

-- ---------- 2. 判断权限用的函数（放在不对外开放的 private 区，别人不能直接调用） ----------
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create or replace function private.is_friend(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.friendships where status = 'accepted'
    and ((requester = a and addressee = b) or (requester = b and addressee = a)));
$$;

create or replace function private.is_member(c uuid, u uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.circle_members where circle_id = c and user_id = u);
$$;

-- 这条记录我能不能看
create or replace function private.can_view(owner uuid, vis text, cid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (
       owner = auth.uid()
    or vis = 'public'
    or (vis = 'friends' and private.is_friend(owner, auth.uid()))
    or (vis = 'circle' and cid is not null and private.is_member(cid, auth.uid()))
  );
$$;

-- 照片/录音文件路径：<用户id>/<记录id>/<文件名>
create or replace function private.can_view_media(path text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare
  parts text[] := string_to_array(path, '/');
  e record;
begin
  if auth.uid() is null or array_length(parts, 1) < 3 then return false; end if;
  if parts[1] = auth.uid()::text then return true; end if;
  if parts[2] !~ '^[0-9a-fA-F-]{36}$' then return false; end if;
  select user_id, visibility, circle_id into e from public.entries where id = parts[2]::uuid;
  if not found or e.user_id::text <> parts[1] then return false; end if;
  return private.can_view(e.user_id, e.visibility, e.circle_id);
end;
$$;

-- ---------- 3. 新用户注册时自动建立个人资料 ----------
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, name)
  values (new.id, left(coalesce(nullif(trim(new.raw_user_meta_data ->> 'name'), ''), split_part(new.email, '@', 1), '新用户'), 30))
  on conflict (id) do nothing;
  return new;
end;
$$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- 已经注册但还没有个人资料的用户，补上
insert into public.profiles (id, name)
select u.id, left(coalesce(nullif(trim(u.raw_user_meta_data ->> 'name'), ''), split_part(u.email, '@', 1), '新用户'), 30)
from auth.users u
on conflict (id) do nothing;

-- 记录修改时间
create or replace function public.touch_updated_at() returns trigger
language plpgsql set search_path = public as $$ begin new.updated_at := now(); return new; end; $$;
drop trigger if exists entries_touch on public.entries;
create trigger entries_touch before update on public.entries
  for each row execute function public.touch_updated_at();

-- ---------- 4. App 调用的功能 ----------
create or replace function public.my_profile()
returns table (id uuid, name text, avatar text, friend_code text)
language sql stable security definer set search_path = public as $$
  select p.id, p.name, p.avatar, p.friend_code from profiles p where p.id = auth.uid();
$$;

-- 用好友码加好友：对方之前也加过你 → 直接成为好友
create or replace function public.add_friend(code text) returns text
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  other uuid;
begin
  if me is null then raise exception '请先登录'; end if;
  select p.id into other from profiles p where p.friend_code = upper(trim(code));
  if other is null then return 'not_found'; end if;
  if other = me then return 'self'; end if;
  if exists (select 1 from friendships where requester = me and addressee = other and status = 'accepted')
     or exists (select 1 from friendships where requester = other and addressee = me and status = 'accepted') then
    return 'already';
  end if;
  if exists (select 1 from friendships where requester = other and addressee = me) then
    update friendships set status = 'accepted' where requester = other and addressee = me;
    return 'accepted';
  end if;
  if exists (select 1 from friendships where requester = me and addressee = other) then return 'pending'; end if;
  insert into friendships (requester, addressee) values (me, other);
  return 'requested';
end;
$$;

create or replace function public.create_circle(circle_name text) returns public.circles
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  c circles;
begin
  if me is null then raise exception '请先登录'; end if;
  if char_length(trim(coalesce(circle_name, ''))) = 0 then raise exception '圈子名称不能是空的'; end if;
  insert into circles (name, owner_id) values (left(trim(circle_name), 30), me) returning * into c;
  insert into circle_members (circle_id, user_id) values (c.id, me);
  return c;
end;
$$;

create or replace function public.join_circle(code text) returns public.circles
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  c circles;
begin
  if me is null then raise exception '请先登录'; end if;
  select * into c from circles where invite_code = upper(trim(code));
  if c.id is null then return null; end if;
  insert into circle_members (circle_id, user_id) values (c.id, me) on conflict do nothing;
  return c;
end;
$$;

-- ---------- 5. 权限（RLS）：每个人只能看到被允许看的东西 ----------
alter table public.profiles       enable row level security;
alter table public.circles        enable row level security;
alter table public.circle_members enable row level security;
alter table public.friendships    enable row level security;
alter table public.entries        enable row level security;

drop policy if exists "profiles read"   on public.profiles;
drop policy if exists "profiles update" on public.profiles;
create policy "profiles read"   on public.profiles for select to authenticated using (true);
create policy "profiles update" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "circles read" on public.circles;
drop policy if exists "circles rename" on public.circles;
create policy "circles read"   on public.circles for select to authenticated using (private.is_member(id, auth.uid()));
create policy "circles rename" on public.circles for update to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());

drop policy if exists "members read"  on public.circle_members;
drop policy if exists "members leave" on public.circle_members;
create policy "members read"  on public.circle_members for select to authenticated using (private.is_member(circle_id, auth.uid()));
create policy "members leave" on public.circle_members for delete to authenticated
  using (user_id = auth.uid() or exists (select 1 from public.circles c where c.id = circle_id and c.owner_id = auth.uid()));

drop policy if exists "friends read"   on public.friendships;
drop policy if exists "friends accept" on public.friendships;
drop policy if exists "friends remove" on public.friendships;
create policy "friends read"   on public.friendships for select to authenticated using (auth.uid() in (requester, addressee));
create policy "friends accept" on public.friendships for update to authenticated using (addressee = auth.uid()) with check (addressee = auth.uid() and status = 'accepted');
create policy "friends remove" on public.friendships for delete to authenticated using (auth.uid() in (requester, addressee));

drop policy if exists "entries read"   on public.entries;
drop policy if exists "entries insert" on public.entries;
drop policy if exists "entries update" on public.entries;
drop policy if exists "entries delete" on public.entries;
create policy "entries read"   on public.entries for select to authenticated using (private.can_view(user_id, visibility, circle_id));
create policy "entries insert" on public.entries for insert to authenticated
  with check (user_id = auth.uid() and (visibility <> 'circle' or private.is_member(circle_id, auth.uid())));
create policy "entries update" on public.entries for update to authenticated using (user_id = auth.uid())
  with check (user_id = auth.uid() and (visibility <> 'circle' or private.is_member(circle_id, auth.uid())));
create policy "entries delete" on public.entries for delete to authenticated using (user_id = auth.uid());

-- ---------- 6. 授权（2026 年新建的 Supabase 项目必须写明） ----------
grant usage on schema public to authenticated;
-- Supabase 默认会给 anon / authenticated 整张表的权限，先全部收回，再只开放需要的
revoke all on public.profiles, public.circles, public.circle_members, public.friendships, public.entries from anon, authenticated;
revoke execute on function public.handle_new_user(), public.touch_updated_at() from public, anon, authenticated;
grant select (id, name, avatar, created_at) on public.profiles to authenticated;
grant update (name, avatar) on public.profiles to authenticated;
grant select on public.circles to authenticated;
grant update (name) on public.circles to authenticated;
grant select, delete on public.circle_members to authenticated;
grant select, delete on public.friendships to authenticated;
grant update (status) on public.friendships to authenticated;
grant select, insert, update, delete on public.entries to authenticated;

revoke execute on function public.my_profile(), public.add_friend(text), public.create_circle(text), public.join_circle(text) from public, anon;
grant execute on function public.my_profile(), public.add_friend(text), public.create_circle(text), public.join_circle(text) to authenticated;
revoke all on function private.is_friend(uuid, uuid), private.is_member(uuid, uuid), private.can_view(uuid, text, uuid), private.can_view_media(text) from public, anon;
grant execute on function private.is_friend(uuid, uuid), private.is_member(uuid, uuid), private.can_view(uuid, text, uuid), private.can_view_media(text) to authenticated;

-- ---------- 7. 照片和录音的存储空间 ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('media', 'media', false, 26214400, array['image/*', 'audio/*', 'video/webm'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "media read"   on storage.objects;
drop policy if exists "media upload" on storage.objects;
drop policy if exists "media delete" on storage.objects;
create policy "media read" on storage.objects for select to authenticated
  using (bucket_id = 'media' and private.can_view_media(name));
create policy "media upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "media delete" on storage.objects for delete to authenticated
  using (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text);


-- ---------- 8. 清除旧版本留下的函数（旧版放在 public，现在搬到 private） ----------
drop function if exists public.can_view_media(text);
drop function if exists public.can_view(uuid, text, uuid);
drop function if exists public.is_friend(uuid, uuid);
drop function if exists public.is_member(uuid, uuid);

-- 完成 ✅
