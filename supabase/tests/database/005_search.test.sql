-- StudyCircle search tests (pgTAP). Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(8);

create temp table ctx (k text primary key, v text);
create schema tests;
grant usage on schema tests to anon, authenticated, service_role;
create function tests.c(p_key text) returns text language sql stable as
  $$ select v from ctx where k = p_key $$;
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
  ('c3333333-3333-3333-3333-333333333333', 'carol@example.com');

select tests.as_user('a1111111-1111-1111-1111-111111111111');
insert into ctx select 'g', public.create_group('Algorithms Club', null, 'engineering', true)::text;
with p as (insert into public.academic_periods (group_id, title, created_by)
           values (tests.c('g')::uuid, 'Semester 1', 'a1111111-1111-1111-1111-111111111111') returning id),
     s as (insert into public.subjects (group_id, period_id, name)
           select tests.c('g')::uuid, id, 'Design and Analysis' from p returning id),
     u as (insert into public.units (group_id, subject_id, unit_number, title)
           select tests.c('g')::uuid, id, 1, 'Divide and Conquer' from s returning id)
insert into public.topics (group_id, unit_id, title)
select tests.c('g')::uuid, id, 'Merge Sort' from u;
with r as (insert into public.resources (group_id, created_by, resource_type, title, source_url)
           values (tests.c('g')::uuid, 'a1111111-1111-1111-1111-111111111111', 'link',
                   'Merge sort explained', 'https://youtu.be/abc') returning id)
insert into ctx select 'link', id::text from r;
insert into public.resources (group_id, created_by, resource_type, title, body)
values (tests.c('g')::uuid, 'a1111111-1111-1111-1111-111111111111', 'note', 'DAA notes',
        'splits the problem into smaller parts');
insert into public.group_messages (group_id, sender_id, body)
values (tests.c('g')::uuid, 'a1111111-1111-1111-1111-111111111111', 'who has the merge sort pdf');

select is((select count(*) from public.search_all('merge')), 3::bigint,
          'a member finds the topic, the shared link and the chat message');
select is((select count(*) from public.search_all('smaller parts') where kind = 'note'), 1::bigint,
          'search looks inside note text');
select is((select count(*) from public.search_all('algorithms') where kind = 'group'), 1::bigint,
          'search finds a group by name');
select is((select count(*) from public.search_all('youtu.be')), 1::bigint,
          'search finds a link by its address');
select is((select count(*) from public.search_all('%%')), 0::bigint,
          'typing wildcard characters does not match everything');
select is((select count(*) from public.search_all('m')), 0::bigint,
          'a one-letter search returns nothing');

select tests.as_user('c3333333-3333-3333-3333-333333333333');
select is((select count(*) from public.search_all('merge')), 0::bigint,
          'an outsider finds nothing from the group');

select tests.as_user('a1111111-1111-1111-1111-111111111111');
update public.resources set deleted_at = now() where id = tests.c('link')::uuid;
select is((select count(*) from public.search_all('merge')), 2::bigint,
          'a deleted item no longer shows up in search');

select tests.as_admin();
select * from finish();
rollback;
