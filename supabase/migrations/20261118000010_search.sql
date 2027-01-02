-- =====================================================================
-- StudyCircle 0010: search
-- One function searches groups, the study map, shared items (titles,
-- descriptions, note text and link addresses) and chat messages.
-- SECURITY INVOKER (the default): Row Level Security applies, so a person only
-- ever finds things inside groups they belong to, and blocked people's
-- messages stay hidden. Text inside PDFs is not searched yet; that needs the
-- AI worker that extracts it.
-- =====================================================================

create index if not exists group_messages_body_trgm
  on public.group_messages using gin (body extensions.gin_trgm_ops);

create or replace function public.search_all(p_query text, p_limit int default 12)
returns table (
  kind text, id uuid, group_id uuid, group_name text, title text,
  snippet text, url text, asset_path text, body text, created_at timestamptz)
language sql stable set search_path = '' as $$
  with q as (
    -- escape % _ \ so typing them cannot match everything
    select '%' || replace(replace(replace(btrim(p_query), '\', '\\'), '%', '\%'), '_', '\_') || '%' as pat,
           char_length(btrim(p_query)) as len
  )
  select * from (
    (select 'group'::text, g.id, g.id, g.name, g.name, null::text, null::text,
            null::text, null::text, g.created_at
     from public.study_groups g, q
     where q.len >= 2 and g.deleted_at is null and g.name ilike q.pat
     order by g.created_at desc limit p_limit)
    union all
    (select 'subject', s.id, s.group_id, g.name, s.name, s.subject_code, null, null, null, s.created_at
     from public.subjects s join public.study_groups g on g.id = s.group_id, q
     where q.len >= 2 and (s.name ilike q.pat or coalesce(s.subject_code, '') ilike q.pat)
     order by s.created_at desc limit p_limit)
    union all
    (select 'unit', u.id, u.group_id, g.name, u.title, null, null, null, null, u.created_at
     from public.units u join public.study_groups g on g.id = u.group_id, q
     where q.len >= 2 and u.title ilike q.pat
     order by u.created_at desc limit p_limit)
    union all
    (select 'topic', t.id, t.group_id, g.name, t.title, null, null, null, null, t.created_at
     from public.topics t join public.study_groups g on g.id = t.group_id, q
     where q.len >= 2 and t.title ilike q.pat
     order by t.created_at desc limit p_limit)
    union all
    (select r.resource_type::text, r.id, r.group_id, g.name, r.title,
            left(coalesce(r.description, r.body, r.source_url), 160), r.source_url,
            (select ra.storage_path from public.resource_assets ra
             where ra.resource_id = r.id order by ra.created_at limit 1),
            r.body, r.created_at
     from public.resources r join public.study_groups g on g.id = r.group_id, q
     where q.len >= 2 and r.deleted_at is null
       and (r.title ilike q.pat or coalesce(r.description, '') ilike q.pat
            or coalesce(r.body, '') ilike q.pat or coalesce(r.source_url, '') ilike q.pat)
     order by r.created_at desc limit p_limit)
    union all
    (select 'message', m.id, m.group_id, g.name, left(m.body, 120), null, null, null, null, m.created_at
     from public.group_messages m join public.study_groups g on g.id = m.group_id, q
     where q.len >= 2 and m.deleted_at is null and m.body is not null
       and m.body ilike q.pat and not public.is_blocked_by_me(m.sender_id)
     order by m.created_at desc limit p_limit)
  ) r;
$$;

revoke execute on function public.search_all(text, int) from public, anon;
grant execute on function public.search_all(text, int) to authenticated;
