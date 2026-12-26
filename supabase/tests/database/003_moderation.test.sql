-- StudyCircle moderation tests (pgTAP). Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

create temp table ctx (k text primary key, v text);
create schema tests;
grant usage on schema tests to anon, authenticated, service_role;
create function tests.c(p_key text) returns text language sql stable as
  $$ select v from ctx where k = p_key $$;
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
create function tests.as_admin() returns void language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
end $$;
grant execute on all functions in schema tests to anon, authenticated, service_role;
grant all on all tables in schema pg_temp to anon, authenticated, service_role;
grant all on all sequences in schema pg_temp to anon, authenticated, service_role;

insert into auth.users (id, email) values
  ('a1111111-1111-1111-1111-111111111111', 'alice@example.com'),   -- owner
  ('b2222222-2222-2222-2222-222222222222', 'bob@example.com'),     -- member
  ('c3333333-3333-3333-3333-333333333333', 'carol@example.com'),   -- member
  ('d4444444-4444-4444-4444-444444444444', 'dave@example.com');    -- outsider

select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'g', public.create_group('Mod group', null, 'engineering', true)::text;
insert into ctx select 'tok', public.create_invite(tests.c('g')::uuid, 24, 5);
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select public.join_group(tests.c('tok'));
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select public.join_group(tests.c('tok'));

-- bob posts a message that carol will report
select tests.as_user('b2222222-2222-2222-2222-222222222222');
insert into public.group_messages (id, group_id, sender_id, body)
values ('11111111-aaaa-4aaa-8aaa-111111111111', tests.c('g')::uuid,
        'b2222222-2222-2222-2222-222222222222', 'something rude');

-- 1-3 reporting
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select lives_ok(
  format($f$insert into public.content_reports (group_id, reporter_id, target_type, target_id, reason)
            values (%L, 'c3333333-3333-3333-3333-333333333333', 'message',
                    '11111111-aaaa-4aaa-8aaa-111111111111', 'harassment')$f$, tests.c('g')),
  'a member can report a message');
select throws_ok(
  format($f$insert into public.content_reports (group_id, reporter_id, target_type, target_id, reason)
            values (%L, 'b2222222-2222-2222-2222-222222222222', 'message',
                    '11111111-aaaa-4aaa-8aaa-111111111111', 'spam')$f$, tests.c('g')),
  '42501', 'new row violates row-level security policy for table "content_reports"',
  'a report cannot be filed in someone else''s name');
select tests.as_user('d4444444-4444-4444-4444-444444444444');
select throws_ok(
  format($f$insert into public.content_reports (group_id, reporter_id, target_type, target_id, reason)
            values (%L, 'd4444444-4444-4444-4444-444444444444', 'message',
                    '11111111-aaaa-4aaa-8aaa-111111111111', 'spam')$f$, tests.c('g')),
  '42501', 'new row violates row-level security policy for table "content_reports"',
  'an outsider cannot file a report in the group');

-- 4-6 who can read reports
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is((select count(*) from public.content_reports), 0::bigint,
          'the person being reported cannot see the report');
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is((select count(*) from public.content_reports), 1::bigint,
          'the reporter sees their own report');
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select is((select count(*) from public.content_reports where status = 'open'), 1::bigint,
          'the owner sees open reports');

-- 7-8 who can resolve them
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is(tests.rows_affected(
            $f$update public.content_reports set status = 'dismissed'$f$),
          0::bigint, 'a plain member cannot close reports');
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select is(tests.rows_affected(
            $f$update public.content_reports set status = 'actioned', resolved_at = now()$f$),
          1::bigint, 'the owner can close a report');

-- 9-10 removing content
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is(tests.rows_affected(
            $f$update public.group_messages set deleted_at = now()
               where id = '11111111-aaaa-4aaa-8aaa-111111111111'$f$),
          0::bigint, 'a member cannot delete someone else''s message');
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select is(tests.rows_affected(
            $f$update public.group_messages set deleted_at = now()
               where id = '11111111-aaaa-4aaa-8aaa-111111111111'$f$),
          1::bigint, 'the owner can delete any message');

-- 11-12 roles and removal
select public.set_member_role(tests.c('g')::uuid, 'b2222222-2222-2222-2222-222222222222', 'admin');
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select throws_ok(
  format($f$select public.remove_member(%L, 'a1111111-1111-1111-1111-111111111111')$f$, tests.c('g')),
  '42501', 'admins can only remove members', 'an admin cannot remove the owner');
select public.remove_member(tests.c('g')::uuid, 'c3333333-3333-3333-3333-333333333333');
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is((select count(*) from public.study_groups), 0::bigint,
          'a member removed by an admin loses access at once');

-- 13-14 the group setting
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is(tests.rows_affected(
            format($f$update public.study_groups set members_can_edit_structure = true where id = %L$f$,
                   tests.c('g'))),
          1::bigint, 'an admin can change the group setting');
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select public.set_member_role(tests.c('g')::uuid, 'b2222222-2222-2222-2222-222222222222', 'member');
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is(tests.rows_affected(
            format($f$update public.study_groups set members_can_edit_structure = false where id = %L$f$,
                   tests.c('g'))),
          0::bigint, 'a plain member cannot change the group setting');

select tests.as_admin();
select * from finish();
rollback;
