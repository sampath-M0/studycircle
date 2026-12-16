-- =====================================================================
-- StudyCircle 0002: academic hierarchy
-- Period -> Subject -> Unit -> Topic, all group-owned.
-- Every child carries group_id and references its parent through a
-- COMPOSITE foreign key (parent_id, group_id), so a topic in Group A can
-- never point at a unit in Group B, even if RLS is bypassed (service role).
-- =====================================================================

create table public.academic_periods (
  id            uuid primary key default gen_random_uuid(),
  group_id      uuid not null references public.study_groups (id) on delete cascade,
  title         text not null check (char_length(btrim(title)) between 1 and 80),
  period_type   text not null default 'semester'
                check (period_type in ('semester', 'term', 'quarter', 'year', 'class', 'custom')),
  sequence_no   int  not null default 0,
  academic_year text,
  -- Hidden holder period for groups with uses_periods = false (change 2).
  is_default    boolean not null default false,
  created_by    uuid references auth.users (id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (id, group_id)
);
create unique index academic_periods_one_default on public.academic_periods (group_id)
  where is_default;
create index academic_periods_group_idx on public.academic_periods (group_id, sequence_no);

create table public.subjects (
  id           uuid primary key default gen_random_uuid(),
  group_id     uuid not null references public.study_groups (id) on delete cascade,
  period_id    uuid not null,
  name         text not null check (char_length(btrim(name)) between 1 and 120),
  subject_code text,
  description  text,
  sequence_no  int not null default 0,
  created_by   uuid references auth.users (id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (id, group_id),
  foreign key (period_id, group_id)
    references public.academic_periods (id, group_id) on delete cascade
);
create index subjects_period_idx on public.subjects (period_id);
create index subjects_group_idx  on public.subjects (group_id);

create table public.units (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references public.study_groups (id) on delete cascade,
  subject_id  uuid not null,
  unit_number int  not null check (unit_number > 0),
  title       text not null check (char_length(btrim(title)) between 1 and 160),
  description text,
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (id, group_id),
  -- deferrable so units can be re-numbered / swapped inside one transaction
  unique (subject_id, unit_number) deferrable initially deferred,
  foreign key (subject_id, group_id)
    references public.subjects (id, group_id) on delete cascade
);
create index units_group_idx on public.units (group_id);

create table public.topics (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references public.study_groups (id) on delete cascade,
  unit_id     uuid not null,
  title       text not null check (char_length(btrim(title)) between 1 and 160),
  description text,
  sequence_no int not null default 0,
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (id, group_id),
  foreign key (unit_id, group_id)
    references public.units (id, group_id) on delete cascade
);
create index topics_unit_idx  on public.topics (unit_id);
create index topics_group_idx on public.topics (group_id);

-- RLS: anyone active in the group reads; can_edit_structure() writes.
do $$
declare
  t text;
begin
  foreach t in array array['academic_periods', 'subjects', 'units', 'topics'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create trigger %I before update on public.%I
                    for each row execute function public.touch_updated_at()',
                   t || '_touch', t);
    execute format('create policy %I on public.%I for select to authenticated
                    using (public.is_group_member(group_id))', t || '_select', t);
    execute format('create policy %I on public.%I for insert to authenticated
                    with check (public.can_edit_structure(group_id))', t || '_insert', t);
    execute format('create policy %I on public.%I for update to authenticated
                    using (public.can_edit_structure(group_id))
                    with check (public.can_edit_structure(group_id))', t || '_update', t);
    execute format('create policy %I on public.%I for delete to authenticated
                    using (public.can_edit_structure(group_id))', t || '_delete', t);
  end loop;
end $$;

-- ---------- create_group: the only way to create a group ---------------
create or replace function public.create_group(
  p_name            text,
  p_description     text default null,
  p_education_level public.education_level default 'other',
  p_uses_periods    boolean default true,
  p_institution     text default null,
  p_course          text default null,
  p_branch          text default null,
  p_academic_year   text default null,
  p_label_config    jsonb default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_uid    uuid := (select auth.uid());
  v_gid    uuid;
  v_labels jsonb;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  v_labels := coalesce(p_label_config, case p_education_level
    when 'school'       then '{"period":"Class","subject":"Subject","unit":"Chapter","topic":"Lesson"}'::jsonb
    when 'intermediate' then '{"period":"Year","subject":"Subject","unit":"Chapter","topic":"Topic"}'::jsonb
    else                     '{"period":"Semester","subject":"Subject","unit":"Unit","topic":"Topic"}'::jsonb
  end);

  insert into public.study_groups (name, description, created_by)
  values (btrim(p_name), p_description, v_uid)
  returning id into v_gid;

  insert into public.group_members (group_id, user_id, role, status)
  values (v_gid, v_uid, 'owner', 'active');

  insert into public.group_academic_profiles
    (group_id, education_level, institution, course, branch, academic_year,
     uses_periods, label_config)
  values
    (v_gid, p_education_level, p_institution, p_course, p_branch, p_academic_year,
     p_uses_periods, v_labels);

  if not p_uses_periods then
    insert into public.academic_periods (group_id, title, period_type, is_default, created_by)
    values (v_gid, 'General', 'custom', true, v_uid);
  end if;

  return v_gid;
end $$;
