-- Full setup: paste this whole file into Supabase → SQL Editor → Run. Safe to run again.

-- ===================== supabase/migrations/0001_schema.sql
-- =====================================================================
-- 0001 · Data tables for the dispatch-center work schedule
-- Every table carries ws (workspace = call center). Dates are YYYY-MM-DD.
-- =====================================================================

create table if not exists public.workspaces (
  id          text primary key,
  name        text not null,
  preset      text,
  created_at  timestamptz not null default now()
);

create table if not exists public.months (
  ws     text not null references public.workspaces(id) on delete cascade,
  month  text not null,                       -- YYYY-MM
  primary key (ws, month)
);

-- free-form workspace settings (shifts, rules, posts, war mode, telegram...) as JSON split into parts
create table if not exists public.settings (
  ws     text not null references public.workspaces(id) on delete cascade,
  key    text not null,
  part   integer not null default 0,
  value  text,
  primary key (ws, key, part)
);

create table if not exists public.employees (
  ws           text not null references public.workspaces(id) on delete cascade,
  id           text not null,
  name         text not null,
  ord          integer,       -- display order in the employee list
  max_month    integer,
  max_week     integer,
  shifts       text,          -- N,M,E
  roles        text,          -- o,d
  eve_night    boolean not null default false,
  sat_double   text,
  no_shabbat   boolean not null default false,
  only_marked  boolean not null default false,
  war_exempt   boolean not null default false,
  off_days     text,
  aliases      text,
  likes        jsonb,
  extra        jsonb,
  primary key (ws, id)
);

-- phone and e-mail are kept apart so that employees cannot read their colleagues' contact details
create table if not exists public.contacts (
  ws     text not null references public.workspaces(id) on delete cascade,
  emp    text not null,
  phone  text,
  email  text,
  primary key (ws, emp)
);

create table if not exists public.exceptions (
  ws         text not null references public.workspaces(id) on delete cascade,
  id         text not null,
  emp        text not null,
  kind       text not null,     -- less | off | max
  from_date  date not null,
  to_date    date not null,
  value      text,
  note       text,
  primary key (ws, id)
);

create table if not exists public.holiday_overrides (
  ws       text not null references public.workspaces(id) on delete cascade,
  date     date not null,
  name     text,
  std      text,               -- sat | fri | none
  removed  boolean not null default false,
  primary key (ws, date)
);

create table if not exists public.assignments (
  ws      text not null references public.workspaces(id) on delete cascade,
  date    date not null,
  emp     text not null,
  slot    text not null default 'main',   -- main | extra (second shift of a double)
  shift   text,                           -- N | M | E (empty = locked day off)
  role    text,                           -- o | d | f
  locked  boolean not null default false,
  post    text,
  primary key (ws, date, emp, slot)
);
create index if not exists assignments_emp_idx on public.assignments (ws, emp, date);

create table if not exists public.requests (
  ws     text not null references public.workspaces(id) on delete cascade,
  date   date not null,
  emp    text not null,
  codes  text not null,
  primary key (ws, date, emp)
);

create table if not exists public.request_notes (
  ws     text not null references public.workspaces(id) on delete cascade,
  month  text not null,
  emp    text not null,
  day    integer not null default 0,     -- 0 = note for the whole month
  idx    integer not null default 0,
  text   text,
  primary key (ws, month, emp, day, idx)
);

create table if not exists public.cell_notes (
  ws    text not null references public.workspaces(id) on delete cascade,
  date  date not null,
  emp   text not null,
  text  text,
  primary key (ws, date, emp)
);

create table if not exists public.away (
  ws     text not null references public.workspaces(id) on delete cascade,
  month  text not null,
  emp    text not null,
  code   text not null,
  primary key (ws, month, emp)
);

create table if not exists public.manual_holidays (
  ws     text not null references public.workspaces(id) on delete cascade,
  month  text not null,
  day    integer not null,
  primary key (ws, month, day)
);

create table if not exists public.tasks (
  ws            text not null references public.workspaces(id) on delete cascade,
  id            text not null,
  gid           text,
  date          date not null,
  type          text,
  name          text,
  shifts        text,
  hours         text,
  note          text,
  participants  text,
  extra         jsonb,
  primary key (ws, id)
);

create table if not exists public.sent_log (
  ws     text not null references public.workspaces(id) on delete cascade,
  month  text not null,
  emp    text not null,
  at     timestamptz not null default now(),
  primary key (ws, month, emp)
);

create table if not exists public.month_extra (
  ws     text not null references public.workspaces(id) on delete cascade,
  month  text not null,
  key    text not null,
  value  text,
  primary key (ws, month, key)
);

-- log of clicks and actions sent by the app (who clicked what, before -> after)
create table if not exists public.audit_log (
  id            text primary key,
  at            timestamptz not null default now(),
  user_id       uuid default auth.uid(),
  user_name     text,
  role          text,
  ws            text,
  tab           text,
  type          text,
  action        text,
  change_count  integer,
  changes       jsonb
);
create index if not exists audit_log_ws_at_idx on public.audit_log (ws, at desc);

-- ===================== supabase/migrations/0002_users_roles.sql
-- =====================================================================
-- 0002 · Users, memberships, invitations and role helpers
-- Roles per workspace: admin (everything), scheduler (schedule work), employee (own schedule + own requests)
-- A superadmin can create workspaces and acts as admin everywhere.
-- =====================================================================

create table if not exists public.profiles (
  id             uuid primary key references auth.users(id) on delete cascade,
  email          text unique,
  display_name   text,
  is_superadmin  boolean not null default false,
  created_at     timestamptz not null default now()
);

create table if not exists public.memberships (
  ws          text not null references public.workspaces(id) on delete cascade,
  user_id     uuid not null references public.profiles(id) on delete cascade,
  role        text not null check (role in ('admin','scheduler','employee')),
  emp_id      text,                 -- the employee row this user is (for "my schedule" and own requests)
  created_at  timestamptz not null default now(),
  primary key (ws, user_id)
);

create table if not exists public.invites (
  ws          text not null references public.workspaces(id) on delete cascade,
  email       text not null,
  role        text not null check (role in ('admin','scheduler','employee')),
  emp_id      text,
  invited_by  uuid default auth.uid(),
  created_at  timestamptz not null default now(),
  primary key (ws, email)
);

-- ---------- helpers used by the row level security policies ----------
create or replace function public.is_superadmin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select p.is_superadmin from public.profiles p where p.id = auth.uid()), false)
$$;

create or replace function public.ws_role(p_ws text) returns text
language sql stable security definer set search_path = public as $$
  select case when public.is_superadmin() then 'admin'
              else (select m.role from public.memberships m where m.ws = p_ws and m.user_id = auth.uid()) end
$$;

create or replace function public.is_member(p_ws text) returns boolean
language sql stable security definer set search_path = public as $$ select public.ws_role(p_ws) is not null $$;

create or replace function public.can_edit(p_ws text) returns boolean
language sql stable security definer set search_path = public as $$ select coalesce(public.ws_role(p_ws) in ('admin','scheduler'), false) $$;

create or replace function public.is_ws_admin(p_ws text) returns boolean
language sql stable security definer set search_path = public as $$ select coalesce(public.ws_role(p_ws) = 'admin', false) $$;

create or replace function public.my_emp(p_ws text) returns text
language sql stable security definer set search_path = public as $$
  select m.emp_id from public.memberships m where m.ws = p_ws and m.user_id = auth.uid()
$$;

-- ---------- a new sign-up gets a profile, and any waiting invitations become memberships ----------
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, display_name)
  values (new.id, lower(new.email), coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1)))
  on conflict (id) do nothing;
  insert into public.memberships (ws, user_id, role, emp_id)
    select i.ws, new.id, i.role, i.emp_id from public.invites i where i.email = lower(new.email)
  on conflict (ws, user_id) do nothing;
  delete from public.invites where email = lower(new.email);
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- RPCs the app calls ----------
create or replace function public.create_workspace(p_id text, p_name text, p_preset text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_superadmin() then raise exception 'רק מנהל-על יכול ליצור סביבת עבודה'; end if;
  insert into public.workspaces (id, name, preset) values (p_id, p_name, nullif(p_preset, ''))
  on conflict (id) do update set name = excluded.name;
  insert into public.memberships (ws, user_id, role) values (p_id, auth.uid(), 'admin')
  on conflict (ws, user_id) do nothing;
end $$;

create or replace function public.invite_member(p_ws text, p_email text, p_role text, p_emp text default null) returns text
language plpgsql security definer set search_path = public as $$
declare v_uid uuid;
begin
  if not public.is_ws_admin(p_ws) then raise exception 'רק מנהל של סביבת העבודה יכול להזמין'; end if;
  if p_role not in ('admin','scheduler','employee') then raise exception 'תפקיד לא תקין'; end if;
  select id into v_uid from public.profiles where email = lower(trim(p_email));
  if v_uid is not null then
    insert into public.memberships (ws, user_id, role, emp_id) values (p_ws, v_uid, p_role, nullif(p_emp, ''))
    on conflict (ws, user_id) do update set role = excluded.role, emp_id = excluded.emp_id;
    return 'added';
  end if;
  insert into public.invites (ws, email, role, emp_id) values (p_ws, lower(trim(p_email)), p_role, nullif(p_emp, ''))
  on conflict (ws, email) do update set role = excluded.role, emp_id = excluded.emp_id;
  return 'invited';
end $$;

-- list_members(p_ws) is defined in 0009_usernames.sql (it shows usernames and last sign-in)

-- my_workspaces() is defined in 0011_service_grants_titles.sql (it also returns the member's custom role)

-- ===================== supabase/migrations/0003_rls.sql
-- =====================================================================
-- 0003 · Row level security: the server enforces who may read and write what
-- =====================================================================

-- schedule data: every member reads, admin + scheduler write
do $$ declare t text; begin
  foreach t in array array['months','employees','holiday_overrides','assignments','cell_notes','manual_holidays','tasks','sent_log','month_extra'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t||'_read', t);
    execute format('drop policy if exists %I on public.%I', t||'_write', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.is_member(ws))', t||'_read', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.can_edit(ws)) with check (public.can_edit(ws))', t||'_write', t);
  end loop;
end $$;

-- requests, personal notes, contact details and personal exceptions: editors see all; an employee sees only their own
do $$ declare t text; begin
  foreach t in array array['requests','request_notes','away','contacts','exceptions'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t||'_read', t);
    execute format('drop policy if exists %I on public.%I', t||'_write', t);
    execute format('drop policy if exists %I on public.%I', t||'_own', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.can_edit(ws) or emp = public.my_emp(ws))', t||'_read', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.can_edit(ws)) with check (public.can_edit(ws))', t||'_write', t);
  end loop;
end $$;
drop policy if exists requests_own on public.requests;
create policy requests_own on public.requests for all to authenticated
  using (emp = public.my_emp(ws)) with check (emp = public.my_emp(ws));
drop policy if exists request_notes_own on public.request_notes;
create policy request_notes_own on public.request_notes for all to authenticated
  using (emp = public.my_emp(ws)) with check (emp = public.my_emp(ws));

-- settings (shifts, standards, rules, war mode): members read, admin writes
alter table public.settings enable row level security;
drop policy if exists settings_read on public.settings;
drop policy if exists settings_write on public.settings;
create policy settings_read on public.settings for select to authenticated using (public.is_member(ws));
create policy settings_write on public.settings for all to authenticated using (public.is_ws_admin(ws)) with check (public.is_ws_admin(ws));

-- workspaces: members read, admin renames; creation only through create_workspace()
alter table public.workspaces enable row level security;
drop policy if exists workspaces_read on public.workspaces;
drop policy if exists workspaces_update on public.workspaces;
create policy workspaces_read on public.workspaces for select to authenticated using (public.is_member(id));
create policy workspaces_update on public.workspaces for update to authenticated using (public.is_ws_admin(id)) with check (public.is_ws_admin(id));

-- the app's click/action log: members add their own rows, only admins read, nobody edits or deletes
alter table public.audit_log enable row level security;
drop policy if exists audit_insert on public.audit_log;
drop policy if exists audit_read on public.audit_log;
create policy audit_insert on public.audit_log for insert to authenticated with check (public.is_member(ws) and user_id = auth.uid());
create policy audit_read on public.audit_log for select to authenticated using (public.is_ws_admin(ws));

-- users
alter table public.profiles enable row level security;
alter table public.memberships enable row level security;
alter table public.invites enable row level security;
drop policy if exists profiles_self on public.profiles;
drop policy if exists profiles_update_self on public.profiles;
create policy profiles_self on public.profiles for select to authenticated using (id = auth.uid() or public.is_superadmin());
create policy profiles_update_self on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
-- a user may change only their display name, never promote themselves
revoke update on public.profiles from authenticated;
grant update (display_name) on public.profiles to authenticated;

drop policy if exists memberships_read on public.memberships;
drop policy if exists memberships_admin on public.memberships;
create policy memberships_read on public.memberships for select to authenticated using (user_id = auth.uid() or public.is_ws_admin(ws));
create policy memberships_admin on public.memberships for all to authenticated using (public.is_ws_admin(ws)) with check (public.is_ws_admin(ws));

drop policy if exists invites_admin on public.invites;
create policy invites_admin on public.invites for all to authenticated using (public.is_ws_admin(ws)) with check (public.is_ws_admin(ws));

-- nothing is readable without signing in
revoke all on all tables in schema public from anon;

-- ===================== supabase/migrations/0004_audit_realtime.sql
-- =====================================================================
-- 0004 · Server-side audit of every data change (cannot be skipped or edited by the app)
--        and live updates between users (Realtime)
-- =====================================================================

create table if not exists public.data_audit (
  id          bigint generated always as identity primary key,
  at          timestamptz not null default now(),
  user_id     uuid default auth.uid(),
  ws          text,
  table_name  text not null,
  op          text not null,
  old_row     jsonb,
  new_row     jsonb
);
create index if not exists data_audit_ws_at_idx on public.data_audit (ws, at desc);

create or replace function public.audit_row() returns trigger
language plpgsql security definer set search_path = public as $$
declare o jsonb; n jsonb;
begin
  if tg_op <> 'INSERT' then o := to_jsonb(old); end if;
  if tg_op <> 'DELETE' then n := to_jsonb(new); end if;
  insert into public.data_audit (user_id, ws, table_name, op, old_row, new_row)
  values (auth.uid(), coalesce(n->>'ws', o->>'ws', n->>'id', o->>'id'), tg_table_name, tg_op, o, n);
  return null;
end $$;

do $$ declare t text; begin
  foreach t in array array['workspaces','months','settings','employees','exceptions','holiday_overrides','assignments','requests','request_notes',
                           'cell_notes','away','contacts','manual_holidays','tasks','sent_log','month_extra','memberships','invites'] loop
    execute format('drop trigger if exists %I on public.%I', 'audit_'||t, t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.audit_row()', 'audit_'||t, t);
  end loop;
end $$;

alter table public.data_audit enable row level security;
drop policy if exists data_audit_read on public.data_audit;
create policy data_audit_read on public.data_audit for select to authenticated using (public.is_ws_admin(ws));

-- live updates: other users see changes within a second or two
do $$ declare t text; begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    create publication supabase_realtime;
  end if;
  foreach t in array array['settings','employees','exceptions','holiday_overrides','assignments','requests','request_notes',
                           'cell_notes','away','contacts','manual_holidays','tasks','sent_log','month_extra','months'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- ===================== supabase/migrations/0005_telegram.sql
-- =====================================================================
-- 0005 · Telegram publishing: scheduled messages sent by the telegram-dispatch function
-- =====================================================================

create table if not exists public.publications (
  id          bigint generated always as identity primary key,
  ws          text not null references public.workspaces(id) on delete cascade,
  month       text,
  text        text not null,
  chat_id     text,                         -- empty = the channel saved in the workspace settings
  send_at     timestamptz not null default now(),
  sent_at     timestamptz,
  error       text,
  created_by  uuid default auth.uid(),
  created_at  timestamptz not null default now()
);
create index if not exists publications_due_idx on public.publications (sent_at, send_at);

alter table public.publications enable row level security;
drop policy if exists publications_rw on public.publications;
create policy publications_rw on public.publications for all to authenticated
  using (public.can_edit(ws)) with check (public.can_edit(ws));

-- run after deploying the function (see README, step 10). replace the two placeholders first.
-- create extension if not exists pg_cron;
-- create extension if not exists pg_net;
-- select cron.schedule('telegram-dispatch', '*/10 * * * *', $cron$
--   select net.http_post(
--     url     := 'https://YOUR-PROJECT-REF.supabase.co/functions/v1/telegram-dispatch',
--     headers := jsonb_build_object('Content-Type','application/json','x-cron-secret','YOUR-CRON-SECRET'),
--     body    := '{}'::jsonb)
-- $cron$);

-- ===================== supabase/migrations/0006_messages.sql
-- =====================================================================
-- 0006 · Messages from employees to the managers
-- An employee writes and sees only their own messages; admins and schedulers read, mark as read and reply.
-- =====================================================================

create table if not exists public.messages (
  id           bigint generated always as identity primary key,
  ws           text not null references public.workspaces(id) on delete cascade,
  user_id      uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  emp          text,                 -- filled by the server from the sender's membership
  sender_name  text,                 -- filled by the server from the sender's profile
  body         text not null check (length(body) between 1 and 2000),
  created_at   timestamptz not null default now(),
  read_at      timestamptz,
  reply        text,
  replied_at   timestamptz,
  replied_by   uuid
);
create index if not exists messages_ws_idx on public.messages (ws, created_at desc);

-- the sender cannot pretend to be someone else: who and which employee are set here
create or replace function public.messages_fill() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.user_id := auth.uid();
  new.emp := public.my_emp(new.ws);
  new.sender_name := (select coalesce(p.display_name, p.email) from public.profiles p where p.id = auth.uid());
  new.read_at := null; new.reply := null; new.replied_at := null; new.replied_by := null;
  return new;
end $$;
drop trigger if exists messages_fill on public.messages;
create trigger messages_fill before insert on public.messages for each row execute function public.messages_fill();

alter table public.messages enable row level security;
drop policy if exists messages_insert on public.messages;
drop policy if exists messages_read on public.messages;
drop policy if exists messages_manage on public.messages;
drop policy if exists messages_delete on public.messages;
create policy messages_insert on public.messages for insert to authenticated with check (public.is_member(ws));
create policy messages_read   on public.messages for select to authenticated using (user_id = auth.uid() or public.can_edit(ws));
create policy messages_manage on public.messages for update to authenticated using (public.can_edit(ws)) with check (public.can_edit(ws));
create policy messages_delete on public.messages for delete to authenticated using (public.can_edit(ws));

drop trigger if exists audit_messages on public.messages;
create trigger audit_messages after insert or update or delete on public.messages for each row execute function public.audit_row();

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages') then
    alter publication supabase_realtime add table public.messages;
  end if;
end $$;

-- ===================== supabase/migrations/0007_handovers.sql
-- =====================================================================
-- 0007 · Shift handover (קבלת משמרת)
-- The shift officer fills a checklist: who arrived, device checklists, gaps.
-- Only the employee assigned as officer (role o) on that date+shift can submit; admins and schedulers can too.
-- The officer sees their own reports; admins and schedulers see all, mark as read.
-- =====================================================================

create table if not exists public.handovers (
  id           bigint generated always as identity primary key,
  ws           text not null references public.workspaces(id) on delete cascade,
  user_id      uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  emp          text,                 -- filled by the server from the sender's membership
  sender_name  text,                 -- filled by the server from the sender's profile
  date         date not null,        -- the schedule day of the shift (a night belongs to the morning it ends)
  shift        text not null check (shift in ('N','M','E')),
  shift_name   text,                 -- as shown that day (in war mode the morning shift is called 'יום')
  staff        jsonb not null default '[]'::jsonb,   -- [{emp,name,post,status:'here'|'late'|'absent',note}]
  devices      jsonb not null default '[]'::jsonb,   -- [{name,items:[{t,ok}],note}]
  gaps         text check (gaps is null or length(gaps) <= 4000),
  issues       int not null default 0,               -- count of absent/late employees and failed items, for highlighting
  created_at   timestamptz not null default now(),
  read_at      timestamptz
);
create index if not exists handovers_ws_idx on public.handovers (ws, date desc, shift);

-- is the current user the officer of this shift?
create or replace function public.is_shift_officer(p_ws text, p_date date, p_shift text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.assignments a
                 where a.ws = p_ws and a.date = p_date and a.shift = p_shift and a.role = 'o'
                   and a.emp = public.my_emp(p_ws))
$$;

create or replace function public.handovers_fill() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.user_id := auth.uid();
  new.emp := public.my_emp(new.ws);
  new.sender_name := (select coalesce(p.display_name, p.email) from public.profiles p where p.id = auth.uid());
  new.read_at := null;
  new.created_at := now();
  return new;
end $$;
drop trigger if exists handovers_fill on public.handovers;
create trigger handovers_fill before insert on public.handovers for each row execute function public.handovers_fill();

alter table public.handovers enable row level security;
drop policy if exists handovers_insert on public.handovers;
drop policy if exists handovers_read on public.handovers;
drop policy if exists handovers_manage on public.handovers;
drop policy if exists handovers_delete on public.handovers;
create policy handovers_insert on public.handovers for insert to authenticated
  with check (public.can_edit(ws) or (public.is_member(ws) and public.is_shift_officer(ws, date, shift)));
create policy handovers_read   on public.handovers for select to authenticated using (user_id = auth.uid() or public.can_edit(ws));
create policy handovers_manage on public.handovers for update to authenticated using (public.can_edit(ws)) with check (public.can_edit(ws));
create policy handovers_delete on public.handovers for delete to authenticated using (public.can_edit(ws));

drop trigger if exists audit_handovers on public.handovers;
create trigger audit_handovers after insert or update or delete on public.handovers for each row execute function public.audit_row();

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'handovers') then
    alter publication supabase_realtime add table public.handovers;
  end if;
end $$;

-- ===================== supabase/migrations/0008_grants.sql
-- =====================================================================
-- 0008 · Explicit table privileges for signed-in users
-- Newer Supabase projects no longer grant table access to the API roles automatically.
-- Access is still decided row by row by the RLS policies (0003 and later); these grants only open the door to them.
-- =====================================================================

grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant execute on all functions in schema public to authenticated;

-- a user may change only their own display name, never is_superadmin
revoke insert, update, delete on public.profiles from authenticated;
grant update (display_name) on public.profiles to authenticated;

-- the server log is written only by triggers
revoke insert, update, delete on public.data_audit from authenticated;

-- anonymous visitors (before sign-in) get no tables at all
revoke all on all tables in schema public from anon;

-- ===================== supabase/migrations/0009_usernames.sql
-- =====================================================================
-- 0009 · Usernames, accounts created by the managers, first-login password change
-- Public sign-up is turned off in the dashboard; accounts are created by the admin-users Edge Function.
-- Sign-in by username goes through the auth-login Edge Function, which looks up the email on the server,
-- so a username never reveals an email address to the browser.
-- =====================================================================

alter table public.profiles add column if not exists username text;
alter table public.profiles add column if not exists must_change_password boolean not null default false;
create unique index if not exists profiles_username_key on public.profiles (lower(username));

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'profiles_username_format') then
    alter table public.profiles add constraint profiles_username_format
      check (username is null or username ~ '^[a-z0-9א-ת._-]{3,32}$');
  end if;
end $$;

-- a new account takes its username and the "change password" flag from what the Edge Function sent
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, display_name, username, must_change_password)
  values (new.id, lower(new.email),
          coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1)),
          nullif(lower(new.raw_user_meta_data->>'username'), ''),
          coalesce((new.raw_user_meta_data->>'must_change')::boolean, false))
  on conflict (id) do nothing;
  insert into public.memberships (ws, user_id, role, emp_id)
    select i.ws, new.id, i.role, i.emp_id from public.invites i where i.email = lower(new.email)
  on conflict (ws, user_id) do nothing;
  delete from public.invites where email = lower(new.email);
  return new;
end $$;

-- the signed-in user finished choosing a personal password
create or replace function public.password_changed() returns void
language sql security definer set search_path = public as $$
  update public.profiles set must_change_password = false where id = auth.uid()
$$;

-- the signed-in user picks a username for themselves (the superadmin, or anyone created before usernames)
create or replace function public.set_my_username(p_username text) returns void
language plpgsql security definer set search_path = public as $$
declare v text := lower(trim(p_username));
begin
  if v !~ '^[a-z0-9א-ת._-]{3,32}$' then raise exception 'שם משתמש: 3 עד 32 תווים, אותיות, ספרות, נקודה, מקף או קו תחתון'; end if;
  if exists (select 1 from public.profiles where lower(username) = v and id <> auth.uid()) then raise exception 'שם המשתמש תפוס'; end if;
  update public.profiles set username = v where id = auth.uid();
end $$;

-- the member list now shows username, last sign-in and whether the temporary password is still in use
drop function if exists public.list_members(text);
create function public.list_members(p_ws text)
returns table (user_id uuid, email text, display_name text, role text, emp_id text, username text,
               last_sign_in_at timestamptz, created_at timestamptz, must_change_password boolean, is_superadmin boolean)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not public.is_member(p_ws) then raise exception 'אין גישה'; end if;
  return query select m.user_id, p.email, p.display_name, m.role, m.emp_id, p.username,
                      u.last_sign_in_at, u.created_at, p.must_change_password, p.is_superadmin
    from public.memberships m join public.profiles p on p.id = m.user_id left join auth.users u on u.id = m.user_id
    where m.ws = p_ws order by coalesce(p.username, p.email);
end $$;

grant execute on function public.password_changed() to authenticated;
grant execute on function public.set_my_username(text) to authenticated;
grant execute on function public.list_members(text) to authenticated;
revoke execute on function public.password_changed() from anon;
revoke execute on function public.set_my_username(text) from anon;
revoke execute on function public.list_members(text) from anon;

-- ===================== supabase/migrations/0010_emp_notes.sql
-- =====================================================================
-- 0010 · Notes on an employee, for the center's admins only
-- Kept in their own table so that schedulers and employees cannot read them, not even through the API.
-- =====================================================================

create table if not exists public.emp_notes (
  id           bigint generated always as identity primary key,
  ws           text not null references public.workspaces(id) on delete cascade,
  emp          text not null,
  body         text not null check (length(body) between 1 and 4000),
  author       uuid default auth.uid(),
  author_name  text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz
);
create index if not exists emp_notes_idx on public.emp_notes (ws, emp, created_at desc);

create or replace function public.emp_notes_fill() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.author := auth.uid();
    new.author_name := (select coalesce(p.display_name, p.email) from public.profiles p where p.id = auth.uid());
    new.created_at := now();
  else
    new.author := old.author; new.author_name := old.author_name; new.created_at := old.created_at; new.updated_at := now();
  end if;
  return new;
end $$;
drop trigger if exists emp_notes_fill on public.emp_notes;
create trigger emp_notes_fill before insert or update on public.emp_notes for each row execute function public.emp_notes_fill();

alter table public.emp_notes enable row level security;
drop policy if exists emp_notes_admin on public.emp_notes;
create policy emp_notes_admin on public.emp_notes for all to authenticated using (public.is_ws_admin(ws)) with check (public.is_ws_admin(ws));

grant select, insert, update, delete on public.emp_notes to authenticated;
grant usage, select on all sequences in schema public to authenticated;
revoke all on public.emp_notes from anon;

drop trigger if exists audit_emp_notes on public.emp_notes;
create trigger audit_emp_notes after insert or update or delete on public.emp_notes for each row execute function public.audit_row();

-- ===================== supabase/migrations/0011_service_grants_titles.sql
-- =====================================================================
-- 0011 · Server key table access, and custom roles ("titles") on memberships
-- New Supabase projects no longer grant table access automatically, not even to the server (service_role) key.
-- Without these grants the admin-users function cannot read profiles/memberships, and creating users fails
-- with "only the center's manager can manage users". Safe to run more than once.
-- =====================================================================

grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant execute on all functions in schema public to service_role;
alter default privileges in schema public grant all on tables to service_role;
alter default privileges in schema public grant all on sequences to service_role;
alter default privileges in schema public grant execute on functions to service_role;

-- a custom role for a member (defined per center in the app, e.g. "shift supervisor"); the server rights stay those of role
alter table public.memberships add column if not exists title text;

drop function if exists public.my_workspaces();
create function public.my_workspaces()
returns table (id text, name text, preset text, role text, emp_id text, title text)
language sql stable security definer set search_path = public as $$
  select w.id, w.name, w.preset, public.ws_role(w.id),
         (select m.emp_id from public.memberships m where m.ws = w.id and m.user_id = auth.uid()),
         (select m.title from public.memberships m where m.ws = w.id and m.user_id = auth.uid())
  from public.workspaces w where public.is_member(w.id) order by w.created_at
$$;

drop function if exists public.list_members(text);
create function public.list_members(p_ws text)
returns table (user_id uuid, email text, display_name text, role text, emp_id text, username text,
               last_sign_in_at timestamptz, created_at timestamptz, must_change_password boolean, is_superadmin boolean, title text)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not public.is_member(p_ws) then raise exception 'אין גישה'; end if;
  return query select m.user_id, p.email, p.display_name, m.role, m.emp_id, p.username,
                      u.last_sign_in_at, u.created_at, p.must_change_password, p.is_superadmin, m.title
    from public.memberships m join public.profiles p on p.id = m.user_id left join auth.users u on u.id = m.user_id
    where m.ws = p_ws order by coalesce(p.username, p.email);
end $$;

grant execute on function public.my_workspaces() to authenticated;
grant execute on function public.list_members(text) to authenticated;
revoke execute on function public.my_workspaces() from anon;
revoke execute on function public.list_members(text) from anon;

-- vacations: an employee may ask (code VP) but only an editor approves (code V) or changes an approved vacation
create or replace function public.requests_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare had boolean := false; has boolean := false;
begin
  if auth.uid() is null or public.can_edit(coalesce(new.ws, old.ws)) then return coalesce(new, old); end if;   -- server side (no signed-in user) and editors are not limited
  if tg_op in ('UPDATE','DELETE') then had := 'V' = any(string_to_array(coalesce(old.codes,''), ',')); end if;
  if tg_op in ('INSERT','UPDATE') then has := 'V' = any(string_to_array(coalesce(new.codes,''), ',')); end if;
  if has and not had then raise exception 'רק מנהל או משבץ מאשרים חופשה'; end if;
  if had and (tg_op = 'DELETE' or not has) then raise exception 'חופשה מאושרת משנה רק מנהל או משבץ'; end if;
  return coalesce(new, old);
end $$;
drop trigger if exists requests_guard on public.requests;
create trigger requests_guard before insert or update or delete on public.requests for each row execute function public.requests_guard();

-- let the API see the new column right away
notify pgrst, 'reload schema';

-- ===================== supabase/migrations/0012_publish.sql
-- =====================================================================
-- 0012 · Publishing: an employee sees the schedule of a month only after it is published
-- A month is published when month_extra has a row with key 'pub' (the app writes it with "פרסם סידור").
-- Managers and schedulers always see everything. Safe to run more than once.
-- =====================================================================

create or replace function public.month_published(p_ws text, p_month text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.month_extra where ws = p_ws and month = p_month and key = 'pub' and coalesce(value, '') not in ('', 'null'))
$$;
grant execute on function public.month_published(text, text) to authenticated;
revoke execute on function public.month_published(text, text) from anon;

-- months that were already in use (up to this month) stay visible: they count as published
insert into public.month_extra (ws, month, key, value)
  select distinct a.ws, to_char(a.date, 'YYYY-MM'), 'pub', '{"at":"' || to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS') || '","by":"עדכון מערכת"}'
  from public.assignments a where to_char(a.date, 'YYYY-MM') <= to_char(now(), 'YYYY-MM')
on conflict (ws, month, key) do nothing;

-- assignments: editors see all; an employee only of published months
drop policy if exists assignments_read on public.assignments;
create policy assignments_read on public.assignments for select to authenticated
  using (public.can_edit(ws) or (public.is_member(ws) and public.month_published(ws, to_char(date, 'YYYY-MM'))));

-- per-month extras: the plans (regular / war) and the publish snapshot only for editors;
-- an employee reads the publish flag and notices, and the partial hours / one-time posts of published months
drop policy if exists month_extra_read on public.month_extra;
create policy month_extra_read on public.month_extra for select to authenticated
  using (public.can_edit(ws) or (public.is_member(ws) and (key in ('pub', 'pubNotes') or (key in ('hrs', 'postAdd') and public.month_published(ws, month)))));

-- cell notes of unpublished months are not shown to employees either
drop policy if exists cell_notes_read on public.cell_notes;
create policy cell_notes_read on public.cell_notes for select to authenticated
  using (public.can_edit(ws) or (public.is_member(ws) and public.month_published(ws, to_char(date, 'YYYY-MM'))));

notify pgrst, 'reload schema';

-- ===================== supabase/migrations/0013_security.sql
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
