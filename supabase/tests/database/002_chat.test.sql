-- StudyCircle chat tests (pgTAP). Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(7);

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
  ('a1111111-1111-1111-1111-111111111111', 'alice@example.com'),
  ('b2222222-2222-2222-2222-222222222222', 'bob@example.com'),
  ('c3333333-3333-3333-3333-333333333333', 'carol@example.com');

-- alice owns a group; bob joins with an invite; carol stays outside
select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'g', public.create_group('Chat group', null, 'engineering', true)::text;
insert into ctx select 'tok', public.create_invite(tests.c('g')::uuid, 24, 5);
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select public.join_group(tests.c('tok'));

-- 1. a member sends a message with an id the app made itself
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select lives_ok(
  format($f$insert into public.group_messages (id, group_id, sender_id, body)
            values ('11111111-aaaa-4aaa-8aaa-111111111111', %L,
                    'a1111111-1111-1111-1111-111111111111', 'hello group')$f$, tests.c('g')),
  'a member can send a message with an app-made id');

-- 2. sending the same id again is rejected, so a retry cannot duplicate it
select throws_ok(
  format($f$insert into public.group_messages (id, group_id, sender_id, body)
            values ('11111111-aaaa-4aaa-8aaa-111111111111', %L,
                    'a1111111-1111-1111-1111-111111111111', 'hello group')$f$, tests.c('g')),
  '23505', null, 'the same message id cannot be inserted twice');

-- 3. nobody can send a message in someone else's name
select throws_ok(
  format($f$insert into public.group_messages (id, group_id, sender_id, body)
            values ('22222222-bbbb-4bbb-8bbb-222222222222', %L,
                    'b2222222-2222-2222-2222-222222222222', 'forged')$f$, tests.c('g')),
  '42501', 'new row violates row-level security policy for table "group_messages"',
  'a message cannot be sent as another user');

-- 4. clients cannot choose the timestamp
select throws_ok(
  format($f$insert into public.group_messages (group_id, sender_id, body, created_at)
            values (%L, 'a1111111-1111-1111-1111-111111111111', 'backdated', '2020-01-01')$f$,
         tests.c('g')),
  '42501', null, 'clients cannot set created_at');

-- 5. another member sees the message
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is((select count(*) from public.group_messages where group_id = tests.c('g')::uuid),
          1::bigint, 'a groupmate sees the message');

-- 6. ...but cannot edit or delete it
select is(tests.rows_affected(
            $f$update public.group_messages set deleted_at = now()
               where id = '11111111-aaaa-4aaa-8aaa-111111111111'$f$),
          0::bigint, 'a groupmate cannot delete someone else''s message');

-- 7. an outsider sees nothing
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is((select count(*) from public.group_messages where group_id = tests.c('g')::uuid),
          0::bigint, 'an outsider cannot read the chat');

select tests.as_admin();
select * from finish();
rollback;
