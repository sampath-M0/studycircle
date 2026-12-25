-- =====================================================================
-- StudyCircle security test suite (pgTAP).  Run with:  supabase test db
-- Everything runs inside one transaction that is rolled back at the end.
-- If any of these fail, do not ship: they are the "unauthorized users cannot
-- access group files or resources" item of the MVP checklist.
-- =====================================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(64);

-- ---------- helpers -------------------------------------------------------
create temp table ctx (k text primary key, v text);
create schema tests;
grant usage on schema tests to anon, authenticated, service_role;

create function tests.c(p_key text) returns text language sql stable as
  $$ select v from ctx where k = p_key $$;
-- rows affected by a statement (a data-modifying CTE cannot sit inside a subquery)
create function tests.rows_affected(p_sql text) returns bigint language plpgsql as $$
declare n bigint;
begin
  execute p_sql;
  get diagnostics n = row_count;
  return n;
end $$;
create function tests.as_user(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function tests.as_anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'anon', true);
end $$;
create function tests.as_service() returns void language plpgsql as $$
begin
  perform set_config('role', 'service_role', true);
end $$;
create function tests.as_admin() returns void language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
end $$;
grant execute on all functions in schema tests to anon, authenticated, service_role;
-- pgTAP keeps its results in temp tables; the test roles must be able to write them.
grant all on all tables in schema pg_temp to anon, authenticated, service_role;
grant all on all sequences in schema pg_temp to anon, authenticated, service_role;

-- users: alice (owner of A), bob (member), carol (owner of B / outsider to A),
--        dave, erin, frank (invite scenarios)
insert into auth.users (id, email) values
  ('a1111111-1111-1111-1111-111111111111', 'alice@example.com'),
  ('b2222222-2222-2222-2222-222222222222', 'bob@example.com'),
  ('c3333333-3333-3333-3333-333333333333', 'carol@example.com'),
  ('d4444444-4444-4444-4444-444444444444', 'dave@example.com'),
  ('e5555555-5555-5555-5555-555555555555', 'erin@example.com'),
  ('f6666666-6666-6666-6666-666666666666', 'frank@example.com');

select is((select count(*) from public.profiles
           where id in ('a1111111-1111-1111-1111-111111111111',
                        'b2222222-2222-2222-2222-222222222222',
                        'c3333333-3333-3333-3333-333333333333',
                        'd4444444-4444-4444-4444-444444444444',
                        'e5555555-5555-5555-5555-555555555555',
                        'f6666666-6666-6666-6666-666666666666')),
          6::bigint, 'a profile row is created for every new auth user');

-- ---------- groups ---------------------------------------------------------
select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'gA', public.create_group('BTech CSE', null, 'engineering', true)::text;
select tests.as_user('c3333333-3333-3333-3333-333333333333');
insert into ctx select 'gB', public.create_group('10th Maths', null, 'school', false)::text;

select tests.as_admin();
select is((select label_config ->> 'unit' from public.group_academic_profiles
           where group_id = tests.c('gB')::uuid), 'Chapter',
          'school groups default to Class/Subject/Chapter/Lesson labels');
select is((select count(*) from public.academic_periods
           where group_id = tests.c('gB')::uuid and is_default), 1::bigint,
          'uses_periods = false creates one hidden default period');

select tests.as_user('a1111111-1111-1111-1111-111111111111');
select is((select count(*) from public.study_groups), 1::bigint,
          'alice sees only her own group');

-- ---------- outsider isolation (carol is not in group A) --------------------
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is((select count(*) from public.study_groups where id = tests.c('gA')::uuid), 0::bigint,
          'outsider cannot read another group');
select is((select count(*) from public.group_members where group_id = tests.c('gA')::uuid), 0::bigint,
          'outsider cannot read another group''s member list');
select is((select count(*) from public.academic_periods where group_id = tests.c('gA')::uuid), 0::bigint,
          'outsider cannot read another group''s academic periods');
select throws_ok(
  format($f$insert into public.resources (group_id, created_by, resource_type, title, body)
            values (%L, %L, 'note', 'x', 'y')$f$,
         tests.c('gA'), 'c3333333-3333-3333-3333-333333333333'),
  '42501', 'new row violates row-level security policy for table "resources"',
  'outsider cannot create a resource in another group');
select throws_ok(
  $f$insert into public.study_groups (name) values ('sneaky')$f$,
  '42501', null, 'direct group creation is blocked (RPC only)');
select throws_ok(
  format($f$update public.group_members set role = 'owner' where group_id = %L$f$, tests.c('gB')),
  '42501', null, 'members cannot edit roles directly (RPC only)');

select tests.as_anon();
select throws_ok($f$select count(*) from public.study_groups$f$, '42501', null,
                 'anon has no access to the schema');

-- ---------- invites ----------------------------------------------------------
select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'tokBob', public.create_invite(tests.c('gA')::uuid, 24, 5);

select tests.as_user('b2222222-2222-2222-2222-222222222222');
select throws_ok(format($f$select public.create_invite(%L, 24, 5)$f$, tests.c('gA')),
                 '42501', 'not allowed', 'a non-member cannot mint invites');
select is((select public.join_group(tests.c('tokBob')))::text, tests.c('gA'),
          'bob joins group A with a valid invite');
select is((select count(*) from public.study_groups), 1::bigint, 'bob now sees group A');
select is((select public.join_group(tests.c('tokBob')))::text, tests.c('gA'),
          'joining twice is idempotent');

select tests.as_user('e5555555-5555-5555-5555-555555555555');
select throws_ok($f$select public.join_group('not-a-real-token')$f$,
                 'P0002', 'invalid or expired invite', 'unknown token is rejected');

-- revoked
select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'tokRevoked', public.create_invite(tests.c('gA')::uuid, 24, 5);
select public.revoke_invite((select id from public.group_invites
                             where token_hash = encode(sha256(convert_to(tests.c('tokRevoked'), 'utf8')), 'hex')));
select tests.as_user('e5555555-5555-5555-5555-555555555555');
select throws_ok(format($f$select public.join_group(%L)$f$, tests.c('tokRevoked')),
                 'P0002', 'invalid or expired invite', 'a revoked invite is rejected');

-- expired
select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'tokExpired', public.create_invite(tests.c('gA')::uuid, 1, 5);
select tests.as_admin();
update public.group_invites set expires_at = now() - interval '1 minute'
where token_hash = encode(sha256(convert_to(tests.c('tokExpired'), 'utf8')), 'hex');
select tests.as_user('e5555555-5555-5555-5555-555555555555');
select throws_ok(format($f$select public.join_group(%L)$f$, tests.c('tokExpired')),
                 'P0002', 'invalid or expired invite', 'an expired invite is rejected');

-- max_uses = 1: dave gets in, erin does not
select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'tokOnce', public.create_invite(tests.c('gA')::uuid, 24, 1);
select tests.as_user('d4444444-4444-4444-4444-444444444444');
select lives_ok(format($f$select public.join_group(%L)$f$, tests.c('tokOnce')),
                'dave uses the single-use invite');
select tests.as_user('e5555555-5555-5555-5555-555555555555');
select throws_ok(format($f$select public.join_group(%L)$f$, tests.c('tokOnce')),
                 'P0002', 'invalid or expired invite', 'a used-up invite is rejected');

-- removed members cannot rejoin; admins cannot remove admins/owners
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select public.remove_member(tests.c('gA')::uuid, 'd4444444-4444-4444-4444-444444444444');
select tests.as_user('d4444444-4444-4444-4444-444444444444');
select is((select count(*) from public.study_groups), 0::bigint, 'a removed member loses access');
select throws_ok(format($f$select public.join_group(%L)$f$, tests.c('tokBob')),
                 'P0002', 'invalid or expired invite', 'a removed member cannot rejoin with an invite');

-- approval flow
select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'tokApprove', public.create_invite(tests.c('gA')::uuid, 24, 5, true);
select tests.as_user('f6666666-6666-6666-6666-666666666666');
select public.join_group(tests.c('tokApprove'));
select is((select count(*) from public.study_groups), 0::bigint,
          'a pending member has no access until approved');
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select public.approve_member(tests.c('gA')::uuid, 'f6666666-6666-6666-6666-666666666666');
select tests.as_user('f6666666-6666-6666-6666-666666666666');
select is((select count(*) from public.study_groups), 1::bigint, 'an approved member gets access');

-- last owner
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select throws_ok(format($f$select public.leave_group(%L)$f$, tests.c('gA')),
                 'P0001', 'a group must keep at least one owner', 'the last owner cannot leave');
select throws_ok(format($f$select public.set_member_role(%L, %L, 'member')$f$,
                        tests.c('gA'), 'a1111111-1111-1111-1111-111111111111'),
                 'P0001', 'a group must keep at least one owner', 'the last owner cannot be demoted');
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select throws_ok(format($f$select public.set_member_role(%L, %L, 'admin')$f$,
                        tests.c('gA'), 'b2222222-2222-2222-2222-222222222222'),
                 '42501', 'only owners can change roles', 'a member cannot promote themselves');

-- profiles: visible only if you share a group
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select is((select count(*) from public.profiles where id = 'b2222222-2222-2222-2222-222222222222'),
          1::bigint, 'alice sees the profile of a groupmate');
select is((select count(*) from public.profiles where id = 'c3333333-3333-3333-3333-333333333333'),
          0::bigint, 'alice cannot see the profile of a stranger');

-- ---------- academic structure ---------------------------------------------
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select throws_ok(
  format($f$insert into public.academic_periods (group_id, title) values (%L, 'Sem 1')$f$, tests.c('gA')),
  '42501', 'new row violates row-level security policy for table "academic_periods"',
  'a plain member cannot edit the structure by default');

select tests.as_user('a1111111-1111-1111-1111-111111111111');
with ins as (insert into public.academic_periods (group_id, title, created_by)
             values (tests.c('gA')::uuid, 'Semester 1', 'a1111111-1111-1111-1111-111111111111')
             returning id)
insert into ctx select 'pA', id::text from ins;
with ins as (insert into public.subjects (group_id, period_id, name)
             values (tests.c('gA')::uuid, tests.c('pA')::uuid, 'DAA') returning id)
insert into ctx select 'sA', id::text from ins;
with ins as (insert into public.units (group_id, subject_id, unit_number, title)
             values (tests.c('gA')::uuid, tests.c('sA')::uuid, 2, 'Divide and Conquer') returning id)
insert into ctx select 'uA', id::text from ins;
with ins as (insert into public.topics (group_id, unit_id, title)
             values (tests.c('gA')::uuid, tests.c('uA')::uuid, 'Merge Sort') returning id)
insert into ctx select 'tA', id::text from ins;
select is((select count(*) from public.topics where group_id = tests.c('gA')::uuid), 1::bigint,
          'an admin builds Period > Subject > Unit > Topic');

update public.study_groups set members_can_edit_structure = true where id = tests.c('gA')::uuid;
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select lives_ok(
  format($f$insert into public.topics (group_id, unit_id, title) values (%L, %L, 'Quick Sort')$f$,
         tests.c('gA'), tests.c('uA')),
  'with members_can_edit_structure on, a member can add topics');

-- group B tree (carol), used for the cross-group integrity test
select tests.as_user('c3333333-3333-3333-3333-333333333333');
with ins as (insert into public.subjects (group_id, period_id, name)
             values (tests.c('gB')::uuid,
                     (select id from public.academic_periods where group_id = tests.c('gB')::uuid),
                     'Algebra') returning id)
insert into ctx select 'sB', id::text from ins;
with ins as (insert into public.units (group_id, subject_id, unit_number, title)
             values (tests.c('gB')::uuid, tests.c('sB')::uuid, 1, 'Equations') returning id)
insert into ctx select 'uB', id::text from ins;

select tests.as_admin();  -- service-role-like access: RLS bypassed, FKs still hold
select throws_ok(
  format($f$insert into public.topics (group_id, unit_id, title) values (%L, %L, 'Leak')$f$,
         tests.c('gA'), tests.c('uB')),
  '23503', null, 'composite FK: a topic in group A cannot reference a unit of group B');

-- ---------- resources, placements, dedupe -----------------------------------
select tests.as_user('a1111111-1111-1111-1111-111111111111');
with ins as (insert into public.resources (group_id, created_by, resource_type, title, source_url,
                                            normalized_url, provider, provider_id)
             values (tests.c('gA')::uuid, 'a1111111-1111-1111-1111-111111111111', 'video',
                     'Merge sort explained', 'https://youtu.be/abc', 'youtube:abc', 'youtube', 'abc')
             returning id)
insert into ctx select 'rA', id::text from ins;

select throws_ok(
  format($f$insert into public.resource_placements (group_id, resource_id, subject_id, topic_id)
            values (%L, %L, %L, %L)$f$, tests.c('gA'), tests.c('rA'), tests.c('sA'), tests.c('tA')),
  '23514', null, 'a placement must point at exactly one academic node');
select throws_ok(
  format($f$insert into public.resource_placements (group_id, resource_id, unit_id)
            values (%L, %L, %L)$f$, tests.c('gA'), tests.c('rA'), tests.c('uB')),
  '23503', null, 'a placement cannot point at another group''s unit');
select lives_ok(
  format($f$insert into public.resource_placements (group_id, resource_id, topic_id)
            values (%L, %L, %L)$f$, tests.c('gA'), tests.c('rA'), tests.c('tA')),
  'a valid placement is accepted');
select throws_ok(
  format($f$insert into public.resources (group_id, created_by, resource_type, title, source_url, normalized_url)
            values (%L, 'a1111111-1111-1111-1111-111111111111', 'video', 'dup', 'https://youtu.be/abc', 'youtube:abc')$f$,
         tests.c('gA')),
  '23505', null, 'duplicate links in one group are detected');

select tests.as_user('c3333333-3333-3333-3333-333333333333');
select lives_ok(
  format($f$insert into public.resources (group_id, created_by, resource_type, title, source_url, normalized_url)
            values (%L, 'c3333333-3333-3333-3333-333333333333', 'video', 'same link, other group', 'https://youtu.be/abc', 'youtube:abc')$f$,
         tests.c('gB')),
  'the same link may exist in a different group');

-- ---------- column privileges ------------------------------------------------
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select throws_ok(
  format($f$update public.resources set processing_status = 'ready' where id = %L$f$, tests.c('rA')),
  '42501', null, 'clients cannot set processing_status');
select throws_ok(
  format($f$update public.resources set extracted_text = 'forged' where id = %L$f$, tests.c('rA')),
  '42501', null, 'clients cannot write extracted_text');
select throws_ok(
  format($f$update public.study_groups set deleted_at = now() where id = %L$f$, tests.c('gA')),
  '42501', null, 'clients cannot soft-delete a group directly');

select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is(tests.rows_affected(format(
            $f$update public.resources set deleted_at = now() where id = %L$f$, tests.c('rA'))),
          0::bigint, 'a member cannot delete another member''s resource');

-- ---------- ingestion queue ---------------------------------------------------
select tests.as_user('a1111111-1111-1111-1111-111111111111');
with ins as (insert into public.resources (group_id, created_by, resource_type, title, body)
             values (tests.c('gA')::uuid, 'a1111111-1111-1111-1111-111111111111', 'note',
                     'My DAA notes', 'Merge sort splits the array in half.') returning id)
insert into ctx select 'nA', id::text from ins;
with ins as (insert into public.resources (group_id, created_by, resource_type, title)
             values (tests.c('gA')::uuid, 'a1111111-1111-1111-1111-111111111111', 'pdf', 'DAA unit 2')
             returning id)
insert into ctx select 'pdfA', id::text from ins;
insert into public.resource_assets (group_id, resource_id, storage_path, mime_type, size_bytes)
values (tests.c('gA')::uuid, tests.c('pdfA')::uuid,
        tests.c('gA') || '/' || tests.c('pdfA') || '/unit2.pdf', 'application/pdf', 1000);

select tests.as_admin();
select is((select job_type from public.processing_jobs where resource_id = tests.c('nA')::uuid),
          'embed', 'a note queues an embed job directly');
select is((select job_type from public.processing_jobs where resource_id = tests.c('pdfA')::uuid),
          'extract', 'an uploaded PDF queues an extract job');
select is((select processing_status::text from public.resources where id = tests.c('pdfA')::uuid),
          'pending', 'the resource is marked pending');

select tests.as_user('a1111111-1111-1111-1111-111111111111');
select throws_ok($f$select count(*) from public.processing_jobs$f$, '42501', null,
                 'clients cannot read the job queue');
select throws_ok($f$select public.claim_processing_job()$f$, '42501', null,
                 'clients cannot claim jobs');
select tests.as_service();
select isnt((select (public.claim_processing_job()).id), null::uuid,
            'the service role can claim a job');

-- ---------- storage -----------------------------------------------------------
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select throws_ok(
  format($f$insert into storage.objects (bucket_id, name, owner)
            values ('group-resources', %L, 'b2222222-2222-2222-2222-222222222222')$f$,
         tests.c('gA') || '/' || tests.c('pdfA') || '/evil.pdf'),
  '42501', 'new row violates row-level security policy for table "objects"',
  'a member cannot upload into someone else''s resource folder');
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select lives_ok(
  format($f$insert into storage.objects (bucket_id, name, owner)
            values ('group-resources', %L, 'a1111111-1111-1111-1111-111111111111')$f$,
         tests.c('gA') || '/' || tests.c('pdfA') || '/unit2.pdf'),
  'the resource owner can upload to its own folder');
select throws_ok(
  $f$insert into storage.objects (bucket_id, name, owner)
     values ('group-resources', 'not-a-uuid/x/y.pdf', 'a1111111-1111-1111-1111-111111111111')$f$,
  '42501', null, 'malformed storage paths are rejected');
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is((select count(*) from storage.objects where bucket_id = 'group-resources'), 1::bigint,
          'a group member can see the file');
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is((select count(*) from storage.objects where bucket_id = 'group-resources'), 0::bigint,
          'an outsider cannot see the file');

-- ---------- AI retrieval ---------------------------------------------------------
select tests.as_admin();
insert into public.resource_chunks (group_id, resource_id, chunk_index, chunk_text, page_number, embedding)
values (tests.c('gA')::uuid, tests.c('rA')::uuid, 0,
        'merge sort divides the array and merges sorted halves', 3,
        array_fill(0.1::real, array[384])::extensions.vector);
insert into public.resource_chunks (group_id, resource_id, chunk_index, chunk_text, embedding)
select tests.c('gB')::uuid, id, 0, 'solving linear equations step by step',
       array_fill(0.1::real, array[384])::extensions.vector
from public.resources where group_id = tests.c('gB')::uuid limit 1;

select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is((select count(*) from public.search_chunks(
            tests.c('gA')::uuid, 'merge sort', array_fill(0.1::real, array[384])::extensions.vector)),
          1::bigint, 'a member searches group A and gets only group A chunks');
select is((select count(*) from public.search_chunks(
            tests.c('gA')::uuid, 'merge sort', array_fill(0.1::real, array[384])::extensions.vector,
            'subject', tests.c('sA')::uuid)),
          1::bigint, 'subject scope includes resources placed on its topics');
select is((select count(*) from public.search_chunks(
            tests.c('gA')::uuid, 'merge sort', array_fill(0.1::real, array[384])::extensions.vector,
            'unit', tests.c('uB')::uuid)),
          0::bigint, 'a scope from another unit returns nothing');

select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is((select count(*) from public.search_chunks(
            tests.c('gA')::uuid, 'merge sort', array_fill(0.1::real, array[384])::extensions.vector)),
          0::bigint, 'retrieval run as an outsider returns nothing (RLS, not app code)');
select throws_ok(
  format($f$insert into public.resource_chunks (group_id, resource_id, chunk_index, chunk_text, embedding)
            values (%L, %L, 9, 'x', array_fill(0.1::real, array[384])::extensions.vector)$f$,
         tests.c('gB'), tests.c('rA')),
  '42501', null, 'clients cannot write chunks');

-- ---------- blocks, notifications, removal ------------------------------------------
select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into public.group_messages (group_id, sender_id, body)
values (tests.c('gA')::uuid, 'a1111111-1111-1111-1111-111111111111', 'hello group');
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is((select count(*) from public.group_messages where group_id = tests.c('gA')::uuid), 1::bigint,
          'bob sees alice''s message');
insert into public.user_blocks (blocker_id, blocked_id)
values ('b2222222-2222-2222-2222-222222222222', 'a1111111-1111-1111-1111-111111111111');
select is((select count(*) from public.group_messages where group_id = tests.c('gA')::uuid), 0::bigint,
          'after blocking alice, bob no longer sees her messages');

select tests.as_admin();
insert into public.notifications (user_id, group_id, type, title) values
  ('a1111111-1111-1111-1111-111111111111', tests.c('gA')::uuid, 'test', 'for alice'),
  ('b2222222-2222-2222-2222-222222222222', tests.c('gA')::uuid, 'test', 'for bob');
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select is((select count(*) from public.notifications), 1::bigint, 'users only see their own notifications');
select is(tests.rows_affected(
            $f$update public.notifications set read_at = now()
               where user_id = 'b2222222-2222-2222-2222-222222222222'$f$),
          0::bigint, 'users cannot mark someone else''s notifications as read');

select public.remove_member(tests.c('gA')::uuid, 'b2222222-2222-2222-2222-222222222222');
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is((select count(*) from public.resources where group_id = tests.c('gA')::uuid), 0::bigint,
          'a removed member can no longer read resources');
select is((select count(*) from storage.objects where bucket_id = 'group-resources'), 0::bigint,
          'a removed member can no longer see files');

select tests.as_admin();
select * from finish();
rollback;
