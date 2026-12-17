-- =====================================================================
-- 0013 · Security hardening. Safe to run more than once.
--  1. the member list (emails, usernames, last sign-in) is for the center's admins only
--  2. a temporary password really has to be replaced: until then the account sees no center data,
--     and the server checks that the new password is not the temporary one
--  3. sign-in attempts are counted, so passwords cannot be guessed (used by the auth-login function)
--  4. grade and training of the employees are visible to admins and schedulers only
-- Run after 0001–0012.
-- =====================================================================

-- a schema the API does not expose: nothing here is reachable from the browser
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

-- ---------- 1. member list: admins only ----------
drop function if exists public.list_members(text);
create function public.list_members(p_ws text)
returns table (user_id uuid, email text, display_name text, role text, emp_id text, username text,
               last_sign_in_at timestamptz, created_at timestamptz, must_change_password boolean, is_superadmin boolean, title text)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not public.is_ws_admin(p_ws) then raise exception 'אין גישה'; end if;
  return query select m.user_id, p.email, p.display_name, m.role, m.emp_id, p.username,
                      u.last_sign_in_at, u.created_at, p.must_change_password, p.is_superadmin, m.title
    from public.memberships m join public.profiles p on p.id = m.user_id left join auth.users u on u.id = m.user_id
    where m.ws = p_ws order by coalesce(p.username, p.email);
end $$;
revoke execute on function public.list_members(text) from public, anon;
grant execute on function public.list_members(text) to authenticated;

-- ---------- 2. temporary passwords ----------
-- the hash of the temporary password, kept where no one can read it
create table if not exists private.temp_pw (
  user_id  uuid primary key references auth.users(id) on delete cascade,
  hash     text not null,
  set_at   timestamptz not null default now()
);

-- the role in a center: none while the account still has a temporary password
create or replace function public.ws_role(p_ws text) returns text
language sql stable security definer set search_path = public as $$
  select case when coalesce((select p.must_change_password from public.profiles p where p.id = auth.uid()), false) then null
              when public.is_superadmin() then 'admin'
              else (select m.role from public.memberships m where m.ws = p_ws and m.user_id = auth.uid()) end
$$;

-- a new account created with a temporary password remembers which password that was
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_must boolean := coalesce((new.raw_user_meta_data->>'must_change')::boolean, false);
begin
  insert into public.profiles (id, email, display_name, username, must_change_password)
  values (new.id, lower(new.email),
          coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1)),
          nullif(lower(new.raw_user_meta_data->>'username'), ''),
          v_must)
  on conflict (id) do nothing;
  if v_must and new.encrypted_password is not null then
    insert into private.temp_pw (user_id, hash) values (new.id, new.encrypted_password)
    on conflict (user_id) do update set hash = excluded.hash, set_at = now();
  end if;
  insert into public.memberships (ws, user_id, role, emp_id)
    select i.ws, new.id, i.role, i.emp_id from public.invites i where i.email = lower(new.email)
  on conflict (ws, user_id) do nothing;
  delete from public.invites where email = lower(new.email);
  return new;
end $$;

-- called by the admin-users function (server key only) right after it sets a temporary password
create or replace function public.mark_temp_password(p_uid uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  update public.profiles set must_change_password = true where id = p_uid;
  insert into private.temp_pw (user_id, hash)
    select u.id, u.encrypted_password from auth.users u where u.id = p_uid and u.encrypted_password is not null
  on conflict (user_id) do update set hash = excluded.hash, set_at = now();
end $$;
revoke execute on function public.mark_temp_password(uuid) from public, anon, authenticated;
grant execute on function public.mark_temp_password(uuid) to service_role;

-- the signed-in user finished choosing a personal password: only if it is really not the temporary one
create or replace function public.password_changed() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if exists (select 1 from private.temp_pw t join auth.users u on u.id = t.user_id
             where t.user_id = auth.uid() and u.encrypted_password = t.hash) then
    raise exception 'הסיסמה עדיין הסיסמה הזמנית. בחר סיסמה חדשה';
  end if;
  update public.profiles set must_change_password = false where id = auth.uid();
  delete from private.temp_pw where user_id = auth.uid();
end $$;
revoke execute on function public.password_changed() from public, anon;
grant execute on function public.password_changed() to authenticated;

-- ---------- 3. counting sign-in attempts ----------
create table if not exists private.login_fail (
  id   bigint generated always as identity primary key,
  key  text not null,                      -- 'u:<username or email>' or 'ip:<address>'
  at   timestamptz not null default now()
);
create index if not exists login_fail_key_at on private.login_fail (key, at);

-- seconds to wait before another attempt: 5 failures of one username, or 30 from one address, within 15 minutes
create or replace function public.login_wait(p_user text, p_ip text) returns integer
language plpgsql stable security definer set search_path = public as $$
declare w1 integer := 0; w2 integer := 0;
begin
  select coalesce(ceil(extract(epoch from (max(at) + interval '15 minutes' - now())))::int, 0) into w1
    from (select at from private.login_fail where key = 'u:' || lower(p_user) and at > now() - interval '15 minutes' order by at desc limit 5) x
    having count(*) >= 5;
  if coalesce(p_ip, '') <> '' then
    select coalesce(ceil(extract(epoch from (max(at) + interval '15 minutes' - now())))::int, 0) into w2
      from (select at from private.login_fail where key = 'ip:' || p_ip and at > now() - interval '15 minutes' order by at desc limit 30) x
      having count(*) >= 30;
  end if;
  return greatest(coalesce(w1, 0), coalesce(w2, 0), 0);
end $$;

create or replace function public.login_result(p_user text, p_ip text, p_ok boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_ok then
    delete from private.login_fail where key = 'u:' || lower(p_user);
  else
    insert into private.login_fail (key) values ('u:' || lower(p_user));
    if coalesce(p_ip, '') <> '' then insert into private.login_fail (key) values ('ip:' || p_ip); end if;
  end if;
  delete from private.login_fail where at < now() - interval '1 day';
end $$;
revoke execute on function public.login_wait(text, text) from public, anon, authenticated;
revoke execute on function public.login_result(text, text, boolean) from public, anon, authenticated;
grant execute on function public.login_wait(text, text) to service_role;
grant execute on function public.login_result(text, text, boolean) to service_role;

-- ---------- 4. grade and training: admins and schedulers only ----------
create table if not exists public.emp_private (
  ws     text not null references public.workspaces(id) on delete cascade,
  emp    text not null,
  grade  integer,
  train  text,              -- training marks, comma separated (t = trainee, m = mentor, ...)
  primary key (ws, emp)
);
alter table public.emp_private enable row level security;
drop policy if exists emp_private_read on public.emp_private;
drop policy if exists emp_private_write on public.emp_private;
create policy emp_private_read on public.emp_private for select to authenticated using (public.can_edit(ws));
create policy emp_private_write on public.emp_private for all to authenticated using (public.can_edit(ws)) with check (public.can_edit(ws));
grant select, insert, update, delete on public.emp_private to authenticated;
grant all on public.emp_private to service_role;
revoke all on public.emp_private from anon;

drop trigger if exists audit_emp_private on public.emp_private;
create trigger audit_emp_private after insert or update or delete on public.emp_private for each row execute function public.audit_row();
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'emp_private') then
    alter publication supabase_realtime add table public.emp_private;
  end if;
end $$;

-- move what is already saved out of the table every member can read
insert into public.emp_private (ws, emp, grade, train)
  select e.ws, e.id,
         case when (e.extra->>'grade') ~ '^\d+$' then (e.extra->>'grade')::int end,
         case when jsonb_typeof(e.extra->'train') = 'array'
              then nullif((select string_agg(x, ',') from jsonb_array_elements_text(e.extra->'train') x), '') end
  from public.employees e
  where e.extra ? 'grade' or e.extra ? 'train'
on conflict (ws, emp) do update set grade = coalesce(excluded.grade, public.emp_private.grade), train = coalesce(excluded.train, public.emp_private.train);
update public.employees set extra = nullif(extra - 'grade' - 'train', '{}'::jsonb)
  where extra ? 'grade' or extra ? 'train';

notify pgrst, 'reload schema';
