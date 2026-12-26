-- =====================================================================
-- StudyCircle 0009: short video uploads
-- Videos are allowed in the private bucket, up to 50 MB per file (the free
-- plan's per-file cap; the app checks the same limit before uploading).
-- Longer videos: share a YouTube link, or upgrade the plan and add resumable
-- uploads later.
-- =====================================================================
update storage.buckets
set file_size_limit = 52428800,
    allowed_mime_types = array[
      'application/pdf',
      'image/jpeg', 'image/png', 'image/webp', 'image/gif',
      'text/plain',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      'audio/mpeg', 'audio/mp4', 'audio/wav',
      'video/mp4', 'video/quicktime', 'video/webm'
    ]
where id = 'group-resources';
