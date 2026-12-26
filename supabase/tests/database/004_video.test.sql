-- StudyCircle video upload settings (pgTAP). Run with: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(4);

select ok((select 'video/mp4' = any (allowed_mime_types) from storage.buckets where id = 'group-resources'),
          'the bucket accepts mp4 videos');
select ok((select 'video/webm' = any (allowed_mime_types) from storage.buckets where id = 'group-resources'),
          'the bucket accepts webm videos');
select is((select file_size_limit from storage.buckets where id = 'group-resources'),
          52428800::bigint, 'the per-file limit is 50 MB');
select is((select public from storage.buckets where id = 'group-resources'),
          false, 'the bucket is still private');

select * from finish();
rollback;
