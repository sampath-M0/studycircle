-- =====================================================================
-- StudyCircle 0005: private storage (change 3)
-- Path convention:  {group_id}/{resource_id}/{filename}
--   folder[1] = group  -> membership check
--   folder[2] = resource -> must exist in that group and belong to the uploader
-- So the upload order is: create the resources row first, then upload the file,
-- then insert the resource_assets row.
-- Files are served only through short-lived signed URLs (bucket is private).
-- Magic-byte validation and malware scanning happen in the process-resource
-- worker; the mime list below is the first, cheap filter.
-- =====================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'group-resources', 'group-resources', false,
  26214400,   -- 25 MB per file; stays under the free-tier global upload cap
  array[
    'application/pdf',
    'image/jpeg', 'image/png', 'image/webp', 'image/gif',
    'text/plain',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'audio/mpeg', 'audio/mp4', 'audio/wav'
  ]
)
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

create policy "group_resources_read" on storage.objects for select to authenticated
  using (
    bucket_id = 'group-resources'
    and public.is_group_member(public.try_uuid((storage.foldername(name))[1]))
  );

create policy "group_resources_upload" on storage.objects for insert to authenticated
  with check (
    bucket_id = 'group-resources'
    and public.is_group_member(public.try_uuid((storage.foldername(name))[1]))
    and exists (
      select 1 from public.resources r
      where r.id = public.try_uuid((storage.foldername(name))[2])
        and r.group_id = public.try_uuid((storage.foldername(name))[1])
        and r.created_by = (select auth.uid())
    )
  );

-- Files are immutable (no UPDATE policy). Delete: uploader or group admin.
create policy "group_resources_delete" on storage.objects for delete to authenticated
  using (
    bucket_id = 'group-resources'
    and exists (
      select 1 from public.resources r
      where r.id = public.try_uuid((storage.foldername(name))[2])
        and r.group_id = public.try_uuid((storage.foldername(name))[1])
        and (r.created_by = (select auth.uid())
             or public.has_group_role(r.group_id, array['owner', 'admin']::public.group_role[]))
    )
  );
