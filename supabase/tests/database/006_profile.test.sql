-- StudyCircle profile, avatar and account-deletion tests (pgTAP).
begin;
create extension if not exists pgtap with schema extensions;
select plan(13);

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
  ('c3333333-3333-3333-3333-333333333333', 'carol@example.com'),
  ('e5555555-5555-5555-5555-555555555555', 'erin@example.com');

select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'g', public.create_group('Shared group', null, 'engineering', true)::text;
insert into ctx select 'tok', public.create_invite(tests.c('g')::uuid, 24, 5);
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select public.join_group(tests.c('tok'));
select tests.as_user('e5555555-5555-5555-5555-555555555555');
select public.create_group('Erin solo', null, 'other', true);

-- profile edits
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select is(tests.rows_affected(
  $f$update public.profiles set about = 'hello', display_name = 'Bobby'
     where id = 'b2222222-2222-2222-2222-222222222222'$f$),
  1::bigint, 'a person can edit their own profile');
select is(tests.rows_affected(
  $f$update public.profiles set about = 'hacked'
     where id = 'a1111111-1111-1111-1111-111111111111'$f$),
  0::bigint, 'a person cannot edit someone else''s profile');
select throws_ok(
  $f$update public.profiles set about = repeat('x', 161)
     where id = 'b2222222-2222-2222-2222-222222222222'$f$,
  '23514', null, 'the about text is limited to 160 characters');
select is(tests.rows_affected(
  $f$update public.profiles set notification_prefs = '{"messages": false}'
     where id = 'b2222222-2222-2222-2222-222222222222'$f$),
  1::bigint, 'a person can save their notification choices');

-- who can see a profile
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select is((select about from public.profiles where id = 'b2222222-2222-2222-2222-222222222222'),
          'hello', 'a groupmate can read the profile');
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is((select count(*) from public.profiles where id = 'b2222222-2222-2222-2222-222222222222'),
          0::bigint, 'a stranger cannot read the profile');

-- profile photos
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select lives_ok(
  $f$insert into storage.objects (bucket_id, name, owner)
     values ('avatars', 'b2222222-2222-2222-2222-222222222222/photo.jpg',
             'b2222222-2222-2222-2222-222222222222')$f$,
  'a person can upload a photo to their own folder');
select throws_ok(
  $f$insert into storage.objects (bucket_id, name, owner)
     values ('avatars', 'a1111111-1111-1111-1111-111111111111/photo.jpg',
             'b2222222-2222-2222-2222-222222222222')$f$,
  '42501', 'new row violates row-level security policy for table "objects"',
  'a person cannot upload into someone else''s folder');
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select is((select count(*) from storage.objects where bucket_id = 'avatars'), 1::bigint,
          'a groupmate can see the photo');
select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is((select count(*) from storage.objects where bucket_id = 'avatars'), 0::bigint,
          'a stranger cannot see the photo');

-- deleting an account
select tests.as_user('a1111111-1111-1111-1111-111111111111');
select throws_ok($f$select public.delete_my_account()$f$, 'P0001',
  $m$Make someone else an owner of "Shared group" first.$m$,
  'the only owner of a group with members cannot delete their account yet');
select tests.as_user('b2222222-2222-2222-2222-222222222222');
select public.delete_my_account();
select tests.as_admin();
select is((select count(*) from public.profiles where id = 'b2222222-2222-2222-2222-222222222222'
           ) + (select count(*) from auth.users where id = 'b2222222-2222-2222-2222-222222222222'),
          0::bigint, 'deleting an account removes the login and the profile');

select tests.as_user('e5555555-5555-5555-5555-555555555555');
select public.delete_my_account();
select tests.as_admin();
select is((select count(*) from public.study_groups where name = 'Erin solo'), 0::bigint,
          'a group with no other members is deleted along with its only owner');

select * from finish();
rollback;
