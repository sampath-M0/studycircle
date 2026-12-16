-- =====================================================================
-- StudyCircle 0001: foundation
-- Profiles, groups, membership, invites, RLS helper functions, RPCs.
-- Design rules:
--   * Users never write to group_members / group_invites directly.
--     All membership changes go through SECURITY DEFINER RPCs below.
--   * Every RLS policy goes through is_group_member() / has_group_role().
--   * Column-level privileges are set in 0007_hardening.sql.
-- =====================================================================

create extension if not exists vector  with schema extensions;
create extension if not exists pg_trgm with schema extensions;

create type public.group_role      as enum ('owner', 'admin', 'member');
create type public.member_status   as enum ('active', 'pending', 'removed', 'left');
create type public.education_level as enum
  ('school', 'intermediate', 'degree', 'engineering', 'postgraduate', 'other');

-- ---------- generic helpers ------------------------------------------
create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

-- Safe uuid cast: returns NULL instead of raising (used by storage policies).
create or replace function public.try_uuid(p text)
returns uuid language plpgsql immutable set search_path = '' as $$
begin
  return p::uuid;
exception when others then
  return null;
end $$;

-- ---------- profiles --------------------------------------------------
create table public.profiles (
  id                 uuid primary key references auth.users (id) on delete cascade,
  display_name       text not null check (char_length(btrim(display_name)) between 1 and 60),
  avatar_path        text,
  preferred_language text not null default 'en',
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create trigger profiles_touch before update on public.profiles
  for each row execute function public.touch_updated_at();

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    left(coalesce(nullif(btrim(new.raw_user_meta_data ->> 'display_name'), ''),
                  split_part(coalesce(new.email, 'student'), '@', 1)), 60)
  );
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- study groups ---------------------------------------------
create table public.study_groups (
  id                         uuid primary key default gen_random_uuid(),
  name                       text not null check (char_length(btrim(name)) between 2 and 80),
  description                text check (char_length(description) <= 500),
  created_by                 uuid references auth.users (id) on delete set null,
  -- Product decision: friend groups should not wait for an admin to add a topic.
  members_can_edit_structure boolean not null default false,
  created_at                 timestamptz not null default now(),
  updated_at                 timestamptz not null default now(),
  deleted_at                 timestamptz
);
create trigger study_groups_touch before update on public.study_groups
  for each row execute function public.touch_updated_at();

-- Group's academic identity + per-group level labels (change 2).
create table public.group_academic_profiles (
  group_id        uuid primary key references public.study_groups (id) on delete cascade,
  education_level public.education_level not null default 'other',
  institution     text,
  course          text,
  branch          text,
  regulation      text,
  academic_year   text,
  -- false => the UI hides "periods"; a hidden default period holds the subjects.
  uses_periods    boolean not null default true,
  -- Labels shown in the UI for each level, e.g. Class/Subject/Chapter/Lesson.
  label_config    jsonb not null
                  default '{"period":"Semester","subject":"Subject","unit":"Unit","topic":"Topic"}'::jsonb,
  constraint label_config_shape check (
    label_config ?& array['period', 'subject', 'unit', 'topic']
    and jsonb_typeof(label_config -> 'period')  = 'string'
    and jsonb_typeof(label_config -> 'subject') = 'string'
    and jsonb_typeof(label_config -> 'unit')    = 'string'
    and jsonb_typeof(label_config -> 'topic')   = 'string'
  )
);

-- ---------- membership -----------------------------------------------
create table public.group_members (
  id                uuid primary key default gen_random_uuid(),
  group_id          uuid not null references public.study_groups (id) on delete cascade,
  user_id           uuid not null references auth.users (id) on delete cascade,
  role              public.group_role not null default 'member',
  status            public.member_status not null default 'active',
  joined_at         timestamptz not null default now(),
  -- Unread count = messages newer than this (replaces a separate reads table).
  chat_last_read_at timestamptz not null default now(),
  unique (group_id, user_id)
);
create index group_members_user_idx on public.group_members (user_id, group_id)
  where status = 'active';
create index group_members_group_idx on public.group_members (group_id, status);

-- A group must always keep at least one active owner.
create or replace function public.enforce_last_owner()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.role = 'owner' and old.status = 'active'
     and (tg_op = 'DELETE' or new.role <> 'owner' or new.status <> 'active') then
    -- Parent already gone (cascade delete of the whole group) => allow.
    if exists (select 1 from public.study_groups g where g.id = old.group_id)
       and not exists (
         select 1 from public.group_members m
         where m.group_id = old.group_id and m.role = 'owner'
           and m.status = 'active' and m.id <> old.id) then
      raise exception 'a group must keep at least one owner' using errcode = 'P0001';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;

create trigger group_members_last_owner
  before update or delete on public.group_members
  for each row execute function public.enforce_last_owner();

-- ---------- invites ---------------------------------------------------
create table public.group_invites (
  id                uuid primary key default gen_random_uuid(),
  group_id          uuid not null references public.study_groups (id) on delete cascade,
  token_hash        text not null unique,          -- sha256 hex; plaintext is never stored
  created_by        uuid references auth.users (id) on delete set null,
  expires_at        timestamptz not null,
  max_uses          int check (max_uses is null or max_uses > 0),
  uses_count        int not null default 0,
  requires_approval boolean not null default false,
  revoked_at        timestamptz,
  created_at        timestamptz not null default now()
);
create index group_invites_group_idx on public.group_invites (group_id);

-- ---------- user blocks (needed by chat / comment policies) -----------
create table public.user_blocks (
  blocker_id uuid not null references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);

-- ---------- RLS helper functions (change 3) ---------------------------
-- SECURITY DEFINER so they bypass RLS on group_members (no recursion).
-- (select auth.uid()) lets Postgres evaluate the uid once per statement.
create or replace function public.is_group_member(p_group uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.group_members gm
    join public.study_groups g on g.id = gm.group_id
    where gm.group_id = p_group
      and gm.user_id  = (select auth.uid())
      and gm.status   = 'active'
      and g.deleted_at is null
  );
$$;

create or replace function public.has_group_role(p_group uuid, p_roles public.group_role[])
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.group_members gm
    join public.study_groups g on g.id = gm.group_id
    where gm.group_id = p_group
      and gm.user_id  = (select auth.uid())
      and gm.status   = 'active'
      and gm.role     = any (p_roles)
      and g.deleted_at is null
  );
$$;

-- Admin/owner, or any member when the group allows member edits.
create or replace function public.can_edit_structure(p_group uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.group_members gm
    join public.study_groups g on g.id = gm.group_id
    where gm.group_id = p_group
      and gm.user_id  = (select auth.uid())
      and gm.status   = 'active'
      and g.deleted_at is null
      and (gm.role in ('owner', 'admin') or g.members_can_edit_structure)
  );
$$;

create or replace function public.shares_group_with(p_user uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.group_members a
    join public.group_members b on b.group_id = a.group_id
    where a.user_id = (select auth.uid()) and a.status = 'active'
      and b.user_id = p_user              and b.status = 'active'
  );
$$;

create or replace function public.is_blocked_by_me(p_user uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.user_blocks ub
    where ub.blocker_id = (select auth.uid()) and ub.blocked_id = p_user
  );
$$;

-- ---------- RLS policies ----------------------------------------------
alter table public.profiles                enable row level security;
alter table public.study_groups            enable row level security;
alter table public.group_academic_profiles enable row level security;
alter table public.group_members           enable row level security;
alter table public.group_invites           enable row level security;
alter table public.user_blocks             enable row level security;

create policy profiles_select on public.profiles for select to authenticated
  using (id = (select auth.uid()) or public.shares_group_with(id));
create policy profiles_update on public.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

create policy groups_select on public.study_groups for select to authenticated
  using (public.is_group_member(id));
create policy groups_update on public.study_groups for update to authenticated
  using (public.has_group_role(id, array['owner', 'admin']::public.group_role[]))
  with check (public.has_group_role(id, array['owner', 'admin']::public.group_role[]));

create policy gap_select on public.group_academic_profiles for select to authenticated
  using (public.is_group_member(group_id));
create policy gap_update on public.group_academic_profiles for update to authenticated
  using (public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]))
  with check (public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]));

create policy members_select on public.group_members for select to authenticated
  using (public.is_group_member(group_id) or user_id = (select auth.uid()));

create policy invites_select on public.group_invites for select to authenticated
  using (public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]));

create policy blocks_select on public.user_blocks for select to authenticated
  using (blocker_id = (select auth.uid()));
create policy blocks_insert on public.user_blocks for insert to authenticated
  with check (blocker_id = (select auth.uid()));
create policy blocks_delete on public.user_blocks for delete to authenticated
  using (blocker_id = (select auth.uid()));

-- ---------- membership RPCs -------------------------------------------
create or replace function public.create_invite(
  p_group uuid,
  p_ttl_hours int default 168,
  p_max_uses int default null,
  p_requires_approval boolean default false)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_token text;
begin
  if not public.has_group_role(p_group, array['owner', 'admin']::public.group_role[]) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if p_ttl_hours not between 1 and 720 then
    raise exception 'ttl must be between 1 and 720 hours' using errcode = '22023';
  end if;
  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into public.group_invites
    (group_id, token_hash, created_by, expires_at, max_uses, requires_approval)
  values
    (p_group, encode(sha256(convert_to(v_token, 'utf8')), 'hex'), (select auth.uid()),
     now() + make_interval(hours => p_ttl_hours), p_max_uses, p_requires_approval);
  return v_token;   -- shown once; only the hash is stored
end $$;

create or replace function public.revoke_invite(p_invite uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_group uuid;
begin
  select group_id into v_group from public.group_invites where id = p_invite;
  if v_group is null
     or not public.has_group_role(v_group, array['owner', 'admin']::public.group_role[]) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update public.group_invites set revoked_at = now()
  where id = p_invite and revoked_at is null;
end $$;

create or replace function public.join_group(p_token text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_uid  uuid := (select auth.uid());
  v_inv  public.group_invites;
  v_mem  public.group_members;
  v_next public.member_status;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  select * into v_inv from public.group_invites
  where token_hash = encode(sha256(convert_to(coalesce(p_token, ''), 'utf8')), 'hex')
  for update;

  -- One generic error for every failure: do not leak which part was wrong.
  if not found
     or v_inv.revoked_at is not null
     or v_inv.expires_at <= now()
     or (v_inv.max_uses is not null and v_inv.uses_count >= v_inv.max_uses)
     or exists (select 1 from public.study_groups g
                where g.id = v_inv.group_id and g.deleted_at is not null) then
    raise exception 'invalid or expired invite' using errcode = 'P0002';
  end if;

  v_next := case when v_inv.requires_approval then 'pending'::public.member_status
                 else 'active'::public.member_status end;

  select * into v_mem from public.group_members
  where group_id = v_inv.group_id and user_id = v_uid;

  if found then
    if v_mem.status = 'removed' then
      raise exception 'invalid or expired invite' using errcode = 'P0002';
    elsif v_mem.status in ('active', 'pending') then
      return v_inv.group_id;                       -- idempotent
    end if;
    update public.group_members set status = v_next, role = 'member', joined_at = now()
    where id = v_mem.id;                           -- status = 'left' -> rejoin
  else
    insert into public.group_members (group_id, user_id, role, status)
    values (v_inv.group_id, v_uid, 'member', v_next);
  end if;

  update public.group_invites set uses_count = uses_count + 1 where id = v_inv.id;
  return v_inv.group_id;
end $$;

create or replace function public.approve_member(p_group uuid, p_user uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.has_group_role(p_group, array['owner', 'admin']::public.group_role[]) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update public.group_members set status = 'active', joined_at = now()
  where group_id = p_group and user_id = p_user and status = 'pending';
end $$;

create or replace function public.remove_member(p_group uuid, p_user uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_caller public.group_role;
  v_target public.group_role;
begin
  select role into v_caller from public.group_members
  where group_id = p_group and user_id = (select auth.uid()) and status = 'active';
  if v_caller is null or v_caller = 'member' then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select role into v_target from public.group_members
  where group_id = p_group and user_id = p_user and status in ('active', 'pending');
  if not found then
    raise exception 'member not found' using errcode = 'P0002';
  end if;
  if v_caller = 'admin' and v_target <> 'member' then
    raise exception 'admins can only remove members' using errcode = '42501';
  end if;
  update public.group_members set status = 'removed'
  where group_id = p_group and user_id = p_user;
end $$;

create or replace function public.set_member_role(
  p_group uuid, p_user uuid, p_role public.group_role)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.has_group_role(p_group, array['owner']::public.group_role[]) then
    raise exception 'only owners can change roles' using errcode = '42501';
  end if;
  update public.group_members set role = p_role
  where group_id = p_group and user_id = p_user and status = 'active';
  if not found then
    raise exception 'member not found' using errcode = 'P0002';
  end if;
end $$;

create or replace function public.leave_group(p_group uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.group_members set status = 'left'
  where group_id = p_group and user_id = (select auth.uid()) and status = 'active';
end $$;

create or replace function public.mark_chat_read(p_group uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.group_members set chat_last_read_at = now()
  where group_id = p_group and user_id = (select auth.uid()) and status = 'active';
end $$;

create or replace function public.delete_group(p_group uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.has_group_role(p_group, array['owner']::public.group_role[]) then
    raise exception 'only the owner can delete a group' using errcode = '42501';
  end if;
  update public.study_groups set deleted_at = now() where id = p_group;
end $$;
