-- =====================================================================
-- StudyCircle 0006: AI ingestion + retrieval (changes 6 and 7)
--
-- PINNED EMBEDDING MODEL: intfloat/multilingual-e5-small, 384 dimensions,
-- self-hosted in the Node service (no third-party sees private notes, no
-- free-tier quota, handles Telugu / Hindi / English). Vectors from
-- different models are not comparable, so the AI Router's fallback applies
-- to answer GENERATION only, never to embeddings. Changing the model means
-- a new column/table and a full re-embed; embedding_model is stored per
-- chunk so that migration can be done safely.
-- =====================================================================

-- ---------- ingestion queue -------------------------------------------
create table public.processing_jobs (
  id           uuid primary key default gen_random_uuid(),
  group_id     uuid not null references public.study_groups (id) on delete cascade,
  resource_id  uuid not null references public.resources (id) on delete cascade,
  job_type     text not null check (job_type in ('extract', 'embed')),
  status       text not null default 'queued'
               check (status in ('queued', 'running', 'done', 'failed')),
  attempts     int  not null default 0,
  max_attempts int  not null default 3,
  run_after    timestamptz not null default now(),
  locked_at    timestamptz,
  last_error   text,
  created_at   timestamptz not null default now()
);
create index processing_jobs_ready_idx on public.processing_jobs (run_after)
  where status in ('queued', 'running');
alter table public.processing_jobs enable row level security;   -- service role only

-- The Node worker calls this with the service role. FOR UPDATE SKIP LOCKED
-- lets several workers run without taking the same job; jobs locked for more
-- than 10 minutes are treated as crashed and are picked up again.
create or replace function public.claim_processing_job(p_job_type text default null)
returns public.processing_jobs language plpgsql security definer set search_path = '' as $$
declare
  j public.processing_jobs;
begin
  select * into j
  from public.processing_jobs
  where ((status = 'queued' and run_after <= now())
         or (status = 'running' and locked_at < now() - interval '10 minutes'))
    and attempts < max_attempts
    and (p_job_type is null or job_type = p_job_type)
  order by run_after
  for update skip locked
  limit 1;

  if not found then
    return null;
  end if;

  update public.processing_jobs
  set status = 'running', attempts = attempts + 1, locked_at = now()
  where id = j.id
  returning * into j;
  return j;
end $$;

-- Uploading a processable file queues text extraction.
create or replace function public.enqueue_asset_processing()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.mime_type in (
       'application/pdf', 'image/jpeg', 'image/png', 'image/webp', 'image/gif',
       'text/plain',
       'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
       'application/vnd.openxmlformats-officedocument.presentationml.presentation') then
    update public.resources
    set processing_status = 'pending', processing_error = null
    where id = new.resource_id and processing_status <> 'processing';
    insert into public.processing_jobs (group_id, resource_id, job_type)
    values (new.group_id, new.resource_id, 'extract');
  end if;
  return new;
end $$;

create trigger resource_assets_enqueue after insert on public.resource_assets
  for each row execute function public.enqueue_asset_processing();

-- Notes already contain text: skip extraction, go straight to chunk + embed.
-- The inner UPDATE does not touch `body`, so the update trigger cannot loop.
create or replace function public.enqueue_note_processing()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.resources
  set processing_status = 'pending', processing_error = null
  where id = new.id;
  insert into public.processing_jobs (group_id, resource_id, job_type)
  values (new.group_id, new.id, 'embed');
  return new;
end $$;

create trigger resources_note_ins after insert on public.resources
  for each row when (new.resource_type = 'note' and new.body is not null)
  execute function public.enqueue_note_processing();
create trigger resources_note_upd after update of body on public.resources
  for each row when (new.resource_type = 'note' and new.body is distinct from old.body)
  execute function public.enqueue_note_processing();

-- ---------- chunks ------------------------------------------------------
create table public.resource_chunks (
  id                uuid primary key default gen_random_uuid(),
  group_id          uuid not null references public.study_groups (id) on delete cascade,
  resource_id       uuid not null,
  chunk_index       int  not null,
  chunk_text        text not null,
  page_number       int,
  timestamp_seconds int,
  token_count       int,
  embedding         extensions.vector(384) not null,
  embedding_model   text not null default 'multilingual-e5-small',
  tsv               tsvector generated always as (to_tsvector('simple', chunk_text)) stored,
  created_at        timestamptz not null default now(),
  unique (resource_id, chunk_index),
  foreign key (resource_id, group_id) references public.resources (id, group_id) on delete cascade
);
create index resource_chunks_group_idx on public.resource_chunks (group_id);
create index resource_chunks_tsv_idx on public.resource_chunks using gin (tsv);
-- Approximate nearest-neighbour index. With group filtering, run queries with
--   set hnsw.iterative_scan = relaxed_order;   (pgvector >= 0.8, as on Supabase)
-- so filtered searches still return enough rows.
create index resource_chunks_embedding_idx on public.resource_chunks
  using hnsw (embedding extensions.vector_cosine_ops);

alter table public.resource_chunks enable row level security;
create policy chunks_select on public.resource_chunks for select to authenticated
  using (public.is_group_member(group_id));
-- writes: service role only (the worker)

-- ---------- scope helper + hybrid retrieval ------------------------------
-- Which resources are inside a group / subject / unit / topic (descendants
-- included)? SECURITY INVOKER: RLS applies, so a non-member gets nothing.
create or replace function public.resources_in_scope(
  p_group uuid, p_scope_type text, p_scope_id uuid default null)
returns table (resource_id uuid)
language sql stable security invoker set search_path = '' as $$
  select r.id
  from public.resources r
  where r.group_id = p_group
    and r.deleted_at is null
    and (
      p_scope_type = 'group'
      or exists (
        select 1 from public.resource_placements rp
        where rp.resource_id = r.id
          and (
            (p_scope_type = 'topic' and rp.topic_id = p_scope_id)
            or (p_scope_type = 'unit' and (
                  rp.unit_id = p_scope_id
                  or rp.topic_id in (select t.id from public.topics t where t.unit_id = p_scope_id)))
            or (p_scope_type = 'subject' and (
                  rp.subject_id = p_scope_id
                  or rp.unit_id in (select u.id from public.units u where u.subject_id = p_scope_id)
                  or rp.topic_id in (select t.id from public.topics t
                                     join public.units u on u.id = t.unit_id
                                     where u.subject_id = p_scope_id)))
          )
      )
    );
$$;

-- Keyword + vector search fused with reciprocal-rank fusion (k = 60).
-- SECURITY INVOKER: call it with the USER's JWT from the AI service, never the
-- service role, so RLS itself guarantees groups cannot leak into each other.
create or replace function public.search_chunks(
  p_group           uuid,
  p_query_text      text,
  p_query_embedding extensions.vector(384),
  p_scope_type      text default 'group',
  p_scope_id        uuid default null,
  p_limit           int  default 8)
returns table (
  chunk_id uuid, resource_id uuid, chunk_text text,
  page_number int, timestamp_seconds int, score double precision)
language sql stable security invoker set search_path = public, extensions as $$
  with scoped as (
    select s.resource_id from public.resources_in_scope(p_group, p_scope_type, p_scope_id) s
  ),
  vec as (
    select c.id,
           row_number() over (order by c.embedding <=> p_query_embedding) as rnk
    from public.resource_chunks c
    where c.group_id = p_group
      and c.resource_id in (select resource_id from scoped)
    order by c.embedding <=> p_query_embedding
    limit p_limit * 4
  ),
  fts as (
    select c.id,
           row_number() over (order by ts_rank_cd(c.tsv, q.query) desc) as rnk
    from public.resource_chunks c,
         websearch_to_tsquery('simple', coalesce(p_query_text, '')) as q(query)
    where c.group_id = p_group
      and c.tsv @@ q.query
      and c.resource_id in (select resource_id from scoped)
    order by ts_rank_cd(c.tsv, q.query) desc
    limit p_limit * 4
  ),
  fused as (
    select u.id, sum(1.0 / (60 + u.rnk)) as score
    from (select id, rnk from vec union all select id, rnk from fts) u
    group by u.id
  )
  select c.id, c.resource_id, c.chunk_text, c.page_number, c.timestamp_seconds,
         f.score::double precision
  from fused f
  join public.resource_chunks c on c.id = f.id
  order by f.score desc
  limit p_limit;
$$;

-- ---------- AI conversations --------------------------------------------
create table public.ai_threads (
  id         uuid primary key default gen_random_uuid(),
  group_id   uuid not null references public.study_groups (id) on delete cascade,
  created_by uuid not null references auth.users (id) on delete cascade,
  title      text,
  scope_type text not null default 'group'
             check (scope_type in ('group', 'subject', 'unit', 'topic')),
  scope_id   uuid,                      -- soft reference; resolved server-side under RLS
  created_at timestamptz not null default now(),
  check ((scope_type = 'group') = (scope_id is null))
);
create index ai_threads_user_idx on public.ai_threads (created_by, group_id, created_at desc);

create table public.ai_messages (
  id         uuid primary key default gen_random_uuid(),
  group_id   uuid not null references public.study_groups (id) on delete cascade,
  thread_id  uuid not null references public.ai_threads (id) on delete cascade,
  role       text not null check (role in ('user', 'assistant', 'system')),
  content    text not null,
  provider   text,
  model_name text,
  created_at timestamptz not null default now()
);
create index ai_messages_thread_idx on public.ai_messages (thread_id, created_at);

create table public.ai_citations (
  id                uuid primary key default gen_random_uuid(),
  group_id          uuid not null references public.study_groups (id) on delete cascade,
  message_id        uuid not null references public.ai_messages (id) on delete cascade,
  resource_id       uuid,
  chunk_id          uuid references public.resource_chunks (id) on delete set null,
  excerpt           text,
  page_number       int,
  timestamp_seconds int
);
create index ai_citations_message_idx on public.ai_citations (message_id);

-- Per-user daily quota ledger (free-tier protection). Service role writes.
create table public.ai_usage (
  user_id    uuid not null references auth.users (id) on delete cascade,
  group_id   uuid not null references public.study_groups (id) on delete cascade,
  usage_date date not null default current_date,
  requests   int  not null default 0,
  tokens     bigint not null default 0,
  primary key (user_id, group_id, usage_date)
);

alter table public.ai_threads   enable row level security;
alter table public.ai_messages  enable row level security;
alter table public.ai_citations enable row level security;
alter table public.ai_usage     enable row level security;

-- AI threads are private to the person who started them.
create policy ai_threads_select on public.ai_threads for select to authenticated
  using (created_by = (select auth.uid()) and public.is_group_member(group_id));
create policy ai_threads_insert on public.ai_threads for insert to authenticated
  with check (created_by = (select auth.uid()) and public.is_group_member(group_id));
create policy ai_threads_update on public.ai_threads for update to authenticated
  using (created_by = (select auth.uid()))
  with check (created_by = (select auth.uid()) and public.is_group_member(group_id));
create policy ai_threads_delete on public.ai_threads for delete to authenticated
  using (created_by = (select auth.uid()));

create policy ai_messages_select on public.ai_messages for select to authenticated
  using (exists (select 1 from public.ai_threads t where t.id = thread_id));
create policy ai_citations_select on public.ai_citations for select to authenticated
  using (exists (select 1 from public.ai_messages m where m.id = message_id));
create policy ai_usage_select on public.ai_usage for select to authenticated
  using (user_id = (select auth.uid()));
