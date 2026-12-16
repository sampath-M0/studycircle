-- =====================================================================
-- StudyCircle 0007: hardening
-- RLS decides WHICH ROWS a user may touch. This file decides WHICH COLUMNS
-- and which tables, so a client can never set processing_status,
-- extracted_text, role, deleted_at on a group, etc. even on rows it owns.
-- Approach: revoke every write from `authenticated`, then allowlist.
-- =====================================================================

-- anon has no business in this schema (the app requires login)
revoke all on all tables in schema public from anon;

revoke insert, update, delete, truncate, references, trigger
  on all tables in schema public from authenticated;

-- ---------- profiles & groups ------------------------------------------
grant update (display_name, avatar_path, preferred_language) on public.profiles to authenticated;
grant update (name, description, members_can_edit_structure)  on public.study_groups to authenticated;
grant update (education_level, institution, course, branch, regulation, academic_year,
              uses_periods, label_config)
  on public.group_academic_profiles to authenticated;
-- group_members / group_invites: no direct writes. RPCs only.
grant insert, delete on public.user_blocks to authenticated;

-- ---------- academics ---------------------------------------------------
grant insert (group_id, title, period_type, sequence_no, academic_year, created_by),
      update (title, period_type, sequence_no, academic_year),
      delete on public.academic_periods to authenticated;
grant insert (group_id, period_id, name, subject_code, description, sequence_no, created_by),
      update (period_id, name, subject_code, description, sequence_no),
      delete on public.subjects to authenticated;
grant insert (group_id, subject_id, unit_number, title, description, created_by),
      update (unit_number, title, description),
      delete on public.units to authenticated;
grant insert (group_id, unit_id, title, description, sequence_no, created_by),
      update (title, description, sequence_no),
      delete on public.topics to authenticated;

-- ---------- resources ---------------------------------------------------
-- processing_status / processing_error / extracted_text / extracted_at /
-- removal_reason are NOT grantable: only the service role writes them.
grant insert (group_id, created_by, resource_type, title, description, body,
              source_url, normalized_url, provider, provider_id),
      update (title, description, body, source_url, deleted_at),
      delete on public.resources to authenticated;
grant insert (group_id, resource_id, subject_id, unit_id, topic_id),
      delete on public.resource_placements to authenticated;
grant insert (group_id, resource_id, storage_path, mime_type, size_bytes, checksum),
      delete on public.resource_assets to authenticated;
grant insert (group_id, resource_id, user_id, body),
      update (body),
      delete on public.resource_comments to authenticated;
grant insert (user_id, resource_id, group_id), delete on public.resource_bookmarks to authenticated;
grant insert (resource_id, group_id, user_id, reaction), delete on public.resource_reactions to authenticated;
grant insert (group_id, resource_id, pinned_by), delete on public.group_pins to authenticated;
grant insert (user_id, resource_id, group_id, last_opened_at),
      update (last_opened_at) on public.resource_views to authenticated;

-- ---------- collaboration ----------------------------------------------
grant insert (group_id, sender_id, body, resource_id, reply_to_message_id),
      update (body, edited_at, deleted_at) on public.group_messages to authenticated;
grant insert (message_id, group_id, user_id, reaction), delete on public.message_reactions to authenticated;
grant insert (group_id, kind, title, description, due_at, subject_id, created_by),
      update (kind, title, description, due_at, subject_id),
      delete on public.deadlines to authenticated;
grant update (read_at) on public.notifications to authenticated;
grant insert (user_id, token, platform), update (last_seen_at), delete
  on public.device_tokens to authenticated;
grant insert (group_id, reporter_id, target_type, target_id, reason, details)
  on public.content_reports to authenticated;
grant update (status, resolved_by, resolved_at) on public.content_reports to authenticated;

-- ---------- AI ----------------------------------------------------------
grant insert (group_id, created_by, title, scope_type, scope_id),
      update (title),
      delete on public.ai_threads to authenticated;
-- ai_messages, ai_citations, resource_chunks, ai_usage: read-only for users

-- ---------- service-only tables -----------------------------------------
revoke all on public.processing_jobs, public.takedown_requests from authenticated;

-- ---------- functions ----------------------------------------------------
revoke execute on all functions in schema public from public, anon;
grant  execute on all functions in schema public to authenticated, service_role;
-- worker-only
revoke execute on function public.claim_processing_job(text) from authenticated;
-- future functions are private until explicitly granted
alter default privileges in schema public revoke execute on functions from public, anon;
