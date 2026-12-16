-- =====================================================================
-- StudyCircle 0004: collaboration, notifications, moderation
-- (change 4: deadlines, device tokens; change 8: reports / blocks / takedown)
-- =====================================================================

create table public.group_messages (
  id                  uuid primary key default gen_random_uuid(),
  group_id            uuid not null references public.study_groups (id) on delete cascade,
  sender_id           uuid not null references auth.users (id) on delete cascade,
  body                text check (body is null or char_length(body) <= 4000),
  resource_id         uuid,
  reply_to_message_id uuid,
  created_at          timestamptz not null default now(),
  edited_at           timestamptz,
  deleted_at          timestamptz,
  check (body is not null or resource_id is not null),
  unique (id, group_id),
  -- SET NULL on a column list (PG15+) so group_id is never nulled.
  foreign key (resource_id, group_id)
    references public.resources (id, group_id) on delete set null (resource_id),
  foreign key (reply_to_message_id, group_id)
    references public.group_messages (id, group_id) on delete set null (reply_to_message_id)
);
create index group_messages_feed_idx on public.group_messages (group_id, created_at desc);

create table public.message_reactions (
  message_id uuid not null,
  group_id   uuid not null references public.study_groups (id) on delete cascade,
  user_id    uuid not null references auth.users (id) on delete cascade,
  reaction   text not null check (char_length(reaction) between 1 and 16),
  created_at timestamptz not null default now(),
  primary key (message_id, user_id, reaction),
  foreign key (message_id, group_id)
    references public.group_messages (id, group_id) on delete cascade
);

-- Assignments and exams (Home screen "upcoming").
create table public.deadlines (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references public.study_groups (id) on delete cascade,
  kind        text not null check (kind in ('assignment', 'exam')),
  title       text not null check (char_length(btrim(title)) between 1 and 160),
  description text,
  due_at      timestamptz not null,
  subject_id  uuid,
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  foreign key (subject_id, group_id)
    references public.subjects (id, group_id) on delete set null (subject_id)
);
create trigger deadlines_touch before update on public.deadlines
  for each row execute function public.touch_updated_at();
create index deadlines_upcoming_idx on public.deadlines (group_id, due_at);

create table public.notifications (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users (id) on delete cascade,
  group_id       uuid references public.study_groups (id) on delete cascade,
  type           text not null,
  title          text not null,
  body           text,
  reference_type text,
  reference_id   uuid,
  read_at        timestamptz,
  created_at     timestamptz not null default now()
);
create index notifications_user_idx on public.notifications (user_id, created_at desc);

create table public.device_tokens (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users (id) on delete cascade,
  token        text not null unique,
  platform     text not null check (platform in ('android', 'ios', 'web')),
  last_seen_at timestamptz not null default now()
);
create index device_tokens_user_idx on public.device_tokens (user_id);

-- In-group reports (Google Play UGC requirement: report + block + moderation).
create table public.content_reports (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references public.study_groups (id) on delete cascade,
  reporter_id uuid not null references auth.users (id) on delete cascade,
  target_type text not null check (target_type in ('resource', 'message', 'comment', 'user')),
  target_id   uuid not null,
  reason      text not null check (reason in
                ('spam', 'harassment', 'inappropriate', 'copyright', 'other')),
  details     text check (char_length(details) <= 1000),
  status      text not null default 'open'
              check (status in ('open', 'reviewing', 'actioned', 'dismissed')),
  resolved_by uuid references auth.users (id) on delete set null,
  resolved_at timestamptz,
  created_at  timestamptz not null default now()
);
create index content_reports_group_idx on public.content_reports (group_id, status);

-- External copyright / takedown notices. Submitted through a public edge
-- function (service role) by people who are not app users; no client access.
create table public.takedown_requests (
  id              uuid primary key default gen_random_uuid(),
  group_id        uuid references public.study_groups (id) on delete set null,
  resource_id     uuid references public.resources (id) on delete set null,
  requester_name  text not null,
  requester_email text not null,
  claimed_work    text not null,
  details         text,
  status          text not null default 'received'
                  check (status in ('received', 'reviewing', 'removed', 'rejected')),
  created_at      timestamptz not null default now(),
  handled_at      timestamptz
);

-- ---------- RLS ---------------------------------------------------------
alter table public.group_messages    enable row level security;
alter table public.message_reactions enable row level security;
alter table public.deadlines         enable row level security;
alter table public.notifications     enable row level security;
alter table public.device_tokens     enable row level security;
alter table public.content_reports   enable row level security;
alter table public.takedown_requests enable row level security;   -- no policies: service role only

create policy messages_select on public.group_messages for select to authenticated
  using (public.is_group_member(group_id) and not public.is_blocked_by_me(sender_id));
create policy messages_insert on public.group_messages for insert to authenticated
  with check (public.is_group_member(group_id) and sender_id = (select auth.uid()));
create policy messages_update on public.group_messages for update to authenticated
  using (sender_id = (select auth.uid())
         or public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]))
  with check (public.is_group_member(group_id));

create policy msg_reactions_select on public.message_reactions for select to authenticated
  using (public.is_group_member(group_id));
create policy msg_reactions_insert on public.message_reactions for insert to authenticated
  with check (user_id = (select auth.uid()) and public.is_group_member(group_id));
create policy msg_reactions_delete on public.message_reactions for delete to authenticated
  using (user_id = (select auth.uid()));

create policy deadlines_select on public.deadlines for select to authenticated
  using (public.is_group_member(group_id));
create policy deadlines_insert on public.deadlines for insert to authenticated
  with check (public.is_group_member(group_id) and created_by = (select auth.uid()));
create policy deadlines_update on public.deadlines for update to authenticated
  using (created_by = (select auth.uid())
         or public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]))
  with check (public.is_group_member(group_id));
create policy deadlines_delete on public.deadlines for delete to authenticated
  using (created_by = (select auth.uid())
         or public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]));

create policy notifications_select on public.notifications for select to authenticated
  using (user_id = (select auth.uid()));
create policy notifications_update on public.notifications for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create policy device_tokens_all on public.device_tokens for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create policy reports_insert on public.content_reports for insert to authenticated
  with check (reporter_id = (select auth.uid()) and public.is_group_member(group_id));
create policy reports_select on public.content_reports for select to authenticated
  using (reporter_id = (select auth.uid())
         or public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]));
create policy reports_update on public.content_reports for update to authenticated
  using (public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]))
  with check (public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]));
