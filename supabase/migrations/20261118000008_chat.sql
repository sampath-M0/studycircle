-- =====================================================================
-- StudyCircle 0008: instant chat
--  * The app creates each message's id itself. The message can appear on
--    screen immediately, and a retry after a bad connection cannot create
--    a duplicate (the second insert fails with 23505 and is treated as sent).
--  * group_messages is added to Realtime so other members get new messages
--    live. Row Level Security still applies: only group members receive them.
-- =====================================================================

grant insert (id) on public.group_messages to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.group_messages;
  end if;
exception when duplicate_object then
  null;  -- already added
end $$;
