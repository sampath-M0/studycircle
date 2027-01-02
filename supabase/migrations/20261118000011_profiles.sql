-- =====================================================================
-- StudyCircle 0011: profiles and settings
--  * about text and notification choices on every profile
--  * a private "avatars" bucket for profile photos (visible to people you
--    share a group with, nobody else)
--  * delete_my_account(): in-app account deletion (required by Google Play)
-- =====================================================================

alter table public.profiles
  add column if not exists about text
    check (about is null or char_length(about) <= 160),
  add column if not exists notification_prefs jsonb not null
    default '{"messages": true, "shares": true, "joins": true, "mentions": true}'::jsonb
    check (jsonb_typeof(notification_prefs) = 'object');

grant update (about, notification_prefs) on public.profiles to authenticated;

-- ---------- profile photos ------------------------------------------------
-- Path: {user_id}/{filename}. Files are never overwritten: a new photo is a
-- new file, and the old one is deleted by the app.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', false, 2097152,
        array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

create policy "avatars_read" on storage.objects for select to authenticated
  using (
    bucket_id = 'avatars'
    and (public.try_uuid((storage.foldername(name))[1]) = (select auth.uid())
         or public.shares_group_with(public.try_uuid((storage.foldername(name))[1])))
  );

create policy "avatars_upload" on storage.objects for insert to authenticated
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

create policy "avatars_delete" on storage.objects for delete to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

-- ---------- delete my account -----------------------------------------------
-- Removes the login and, through the database's cascades, the profile, the
-- memberships, and everything this person shared or wrote. A group whose only
-- owner is leaving must first be handed to someone else; a group with no other
-- members is deleted with the account.
create or replace function public.delete_my_account()
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  g record;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  for g in
    select m.group_id, sg.name,
           exists (select 1 from public.group_members o
                   where o.group_id = m.group_id and o.user_id <> v_uid
                     and o.status = 'active') as has_others
    from public.group_members m
    join public.study_groups sg on sg.id = m.group_id
    where m.user_id = v_uid and m.role = 'owner' and m.status = 'active'
      and not exists (select 1 from public.group_members o2
                      where o2.group_id = m.group_id and o2.role = 'owner'
                        and o2.status = 'active' and o2.user_id <> v_uid)
  loop
    if g.has_others then
      raise exception 'Make someone else an owner of "%" first.', g.name
        using errcode = 'P0001';
    end if;
    delete from public.study_groups where id = g.group_id;
  end loop;

  delete from auth.users where id = v_uid;
end $$;

revoke execute on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
