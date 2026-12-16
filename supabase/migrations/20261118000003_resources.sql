-- =====================================================================
-- StudyCircle 0003: resources
-- * resources hold content metadata; files live in resource_assets.
-- * A resource is placed in the academic tree through resource_placements
--   (0..n placements). Zero placements = general group feed. (change 1)
-- * processing_status / extracted_text exist from day one so the AI
--   ingestion pipeline needs no data migration later. (change 6)
-- * normalized_url / provider / provider_id drive duplicate detection.
-- =====================================================================

create type public.resource_type as enum
  ('link', 'video', 'image', 'pdf', 'document', 'note', 'audio', 'other');
create type public.processing_status as enum
  ('not_required', 'pending', 'processing', 'ready', 'failed');

create table public.resources (
  id                uuid primary key default gen_random_uuid(),
  group_id          uuid not null references public.study_groups (id) on delete cascade,
  created_by        uuid not null references auth.users (id) on delete cascade,
  resource_type     public.resource_type not null,
  title             text not null check (char_length(btrim(title)) between 1 and 200),
  description       text,
  body              text,                      -- note content (type = 'note')
  source_url        text,
  normalized_url    text,                      -- computed by the client / edge function
  provider          text,                      -- 'youtube', 'drive', 'web', ...
  provider_id       text,                      -- e.g. YouTube video id
  processing_status public.processing_status not null default 'not_required',
  processing_error  text,
  extracted_text    text,                      -- written only by the service role
  extracted_at      timestamptz,
  removal_reason    text,
  deleted_at        timestamptz,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  -- Keyword search over metadata + note body. 'simple' config: no English
  -- stemming, so Telugu / Hindi / mixed-language titles still match.
  search_tsv        tsvector generated always as (
      setweight(to_tsvector('simple', coalesce(title, '')),       'A') ||
      setweight(to_tsvector('simple', coalesce(description, '')), 'B') ||
      setweight(to_tsvector('simple', coalesce(body, '')),        'C')
    ) stored,
  unique (id, group_id),
  check (resource_type <> 'link' or source_url is not null)
);
create trigger resources_touch before update on public.resources
  for each row execute function public.touch_updated_at();

create index resources_group_created_idx on public.resources (group_id, created_at desc)
  where deleted_at is null;
create index resources_tsv_idx   on public.resources using gin (search_tsv);
create index resources_title_trgm on public.resources using gin (title extensions.gin_trgm_ops);
create unique index resources_group_url_uniq on public.resources (group_id, normalized_url)
  where normalized_url is not null and deleted_at is null;
create index resources_provider_idx on public.resources (group_id, provider, provider_id)
  where provider_id is not null;

-- Exactly one academic node per placement row.
create table public.resource_placements (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references public.study_groups (id) on delete cascade,
  resource_id uuid not null,
  subject_id  uuid,
  unit_id     uuid,
  topic_id    uuid,
  created_at  timestamptz not null default now(),
  check (num_nonnulls(subject_id, unit_id, topic_id) = 1),
  -- MATCH SIMPLE: a FK is only enforced when all its columns are non-null,
  -- so each of the three below applies only to the node that is set.
  foreign key (resource_id, group_id) references public.resources (id, group_id) on delete cascade,
  foreign key (subject_id,  group_id) references public.subjects  (id, group_id) on delete cascade,
  foreign key (unit_id,     group_id) references public.units     (id, group_id) on delete cascade,
  foreign key (topic_id,    group_id) references public.topics    (id, group_id) on delete cascade
);
create unique index placements_subject_uniq on public.resource_placements (resource_id, subject_id)
  where subject_id is not null;
create unique index placements_unit_uniq on public.resource_placements (resource_id, unit_id)
  where unit_id is not null;
create unique index placements_topic_uniq on public.resource_placements (resource_id, topic_id)
  where topic_id is not null;
create index placements_group_idx   on public.resource_placements (group_id);
create index placements_subject_idx on public.resource_placements (subject_id) where subject_id is not null;
create index placements_unit_idx    on public.resource_placements (unit_id)    where unit_id    is not null;
create index placements_topic_idx   on public.resource_placements (topic_id)   where topic_id   is not null;

-- Storage path convention (change 3):  {group_id}/{resource_id}/{filename}
create table public.resource_assets (
  id           uuid primary key default gen_random_uuid(),
  group_id     uuid not null references public.study_groups (id) on delete cascade,
  resource_id  uuid not null,
  storage_path text not null,
  mime_type    text,
  size_bytes   bigint check (size_bytes is null or size_bytes >= 0),
  checksum     text,
  created_at   timestamptz not null default now(),
  foreign key (resource_id, group_id) references public.resources (id, group_id) on delete cascade,
  check (storage_path like (group_id::text || '/' || resource_id::text || '/%'))
);
create unique index resource_assets_path_uniq on public.resource_assets (storage_path);
create index resource_assets_resource_idx on public.resource_assets (resource_id);

create table public.resource_comments (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references public.study_groups (id) on delete cascade,
  resource_id uuid not null,
  user_id     uuid not null references auth.users (id) on delete cascade,
  body        text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  foreign key (resource_id, group_id) references public.resources (id, group_id) on delete cascade
);
create trigger resource_comments_touch before update on public.resource_comments
  for each row execute function public.touch_updated_at();
create index resource_comments_resource_idx on public.resource_comments (resource_id, created_at);

create table public.resource_bookmarks (
  user_id     uuid not null references auth.users (id) on delete cascade,
  resource_id uuid not null,
  group_id    uuid not null references public.study_groups (id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (user_id, resource_id),
  foreign key (resource_id, group_id) references public.resources (id, group_id) on delete cascade
);

create table public.resource_reactions (
  resource_id uuid not null,
  group_id    uuid not null references public.study_groups (id) on delete cascade,
  user_id     uuid not null references auth.users (id) on delete cascade,
  reaction    text not null check (reaction in ('like', 'useful', 'thanks')),
  created_at  timestamptz not null default now(),
  primary key (resource_id, user_id, reaction),
  foreign key (resource_id, group_id) references public.resources (id, group_id) on delete cascade
);

create table public.group_pins (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references public.study_groups (id) on delete cascade,
  resource_id uuid not null,
  pinned_by   uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  unique (group_id, resource_id),
  foreign key (resource_id, group_id) references public.resources (id, group_id) on delete cascade
);

-- "Recently opened" (Home screen + library filter).
create table public.resource_views (
  user_id        uuid not null references auth.users (id) on delete cascade,
  resource_id    uuid not null,
  group_id       uuid not null references public.study_groups (id) on delete cascade,
  last_opened_at timestamptz not null default now(),
  primary key (user_id, resource_id),
  foreign key (resource_id, group_id) references public.resources (id, group_id) on delete cascade
);
create index resource_views_recent_idx on public.resource_views (user_id, last_opened_at desc);

-- ---------- RLS ---------------------------------------------------------
alter table public.resources          enable row level security;
alter table public.resource_placements enable row level security;
alter table public.resource_assets    enable row level security;
alter table public.resource_comments  enable row level security;
alter table public.resource_bookmarks enable row level security;
alter table public.resource_reactions enable row level security;
alter table public.group_pins         enable row level security;
alter table public.resource_views     enable row level security;

-- Soft-deleted rows stay readable by members at the DB level; clients filter
-- deleted_at is null (a SELECT policy that hides rows also breaks soft-delete UPDATEs).
create policy resources_select on public.resources for select to authenticated
  using (public.is_group_member(group_id));
create policy resources_insert on public.resources for insert to authenticated
  with check (public.is_group_member(group_id) and created_by = (select auth.uid()));
create policy resources_update on public.resources for update to authenticated
  using (created_by = (select auth.uid())
         or public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]))
  with check (public.is_group_member(group_id));
create policy resources_delete on public.resources for delete to authenticated
  using (public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]));

-- placements / assets: writable by the resource's creator or a group admin
create policy placements_select on public.resource_placements for select to authenticated
  using (public.is_group_member(group_id));
create policy placements_insert on public.resource_placements for insert to authenticated
  with check (exists (
    select 1 from public.resources r
    where r.id = resource_id and r.group_id = resource_placements.group_id
      and (r.created_by = (select auth.uid())
           or public.has_group_role(r.group_id, array['owner', 'admin']::public.group_role[]))));
create policy placements_delete on public.resource_placements for delete to authenticated
  using (exists (
    select 1 from public.resources r
    where r.id = resource_id and r.group_id = resource_placements.group_id
      and (r.created_by = (select auth.uid())
           or public.has_group_role(r.group_id, array['owner', 'admin']::public.group_role[]))));

create policy assets_select on public.resource_assets for select to authenticated
  using (public.is_group_member(group_id));
create policy assets_insert on public.resource_assets for insert to authenticated
  with check (exists (
    select 1 from public.resources r
    where r.id = resource_id and r.group_id = resource_assets.group_id
      and r.created_by = (select auth.uid())));
create policy assets_delete on public.resource_assets for delete to authenticated
  using (exists (
    select 1 from public.resources r
    where r.id = resource_id and r.group_id = resource_assets.group_id
      and (r.created_by = (select auth.uid())
           or public.has_group_role(r.group_id, array['owner', 'admin']::public.group_role[]))));

create policy comments_select on public.resource_comments for select to authenticated
  using (public.is_group_member(group_id) and not public.is_blocked_by_me(user_id));
create policy comments_insert on public.resource_comments for insert to authenticated
  with check (public.is_group_member(group_id) and user_id = (select auth.uid()));
create policy comments_update on public.resource_comments for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy comments_delete on public.resource_comments for delete to authenticated
  using (user_id = (select auth.uid())
         or public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]));

create policy bookmarks_select on public.resource_bookmarks for select to authenticated
  using (user_id = (select auth.uid()));
create policy bookmarks_insert on public.resource_bookmarks for insert to authenticated
  with check (user_id = (select auth.uid()) and public.is_group_member(group_id));
create policy bookmarks_delete on public.resource_bookmarks for delete to authenticated
  using (user_id = (select auth.uid()));

create policy reactions_select on public.resource_reactions for select to authenticated
  using (public.is_group_member(group_id));
create policy reactions_insert on public.resource_reactions for insert to authenticated
  with check (user_id = (select auth.uid()) and public.is_group_member(group_id));
create policy reactions_delete on public.resource_reactions for delete to authenticated
  using (user_id = (select auth.uid()));

create policy pins_select on public.group_pins for select to authenticated
  using (public.is_group_member(group_id));
create policy pins_insert on public.group_pins for insert to authenticated
  with check (pinned_by = (select auth.uid())
              and public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]));
create policy pins_delete on public.group_pins for delete to authenticated
  using (public.has_group_role(group_id, array['owner', 'admin']::public.group_role[]));

create policy views_select on public.resource_views for select to authenticated
  using (user_id = (select auth.uid()));
create policy views_insert on public.resource_views for insert to authenticated
  with check (user_id = (select auth.uid()) and public.is_group_member(group_id));
create policy views_update on public.resource_views for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
