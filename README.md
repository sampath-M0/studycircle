# StudyCircle: backend foundation (Step 1)

Supabase migrations + pgTAP security tests for the group-based study app.

## Run it

```bash
# once: install the Supabase CLI and Docker, then from the repo root
supabase init            # skip if supabase/config.toml already exists
supabase start           # local Postgres, Auth, Storage, Realtime
supabase db reset        # applies supabase/migrations/* in order
supabase test db         # runs supabase/tests/database/*.test.sql (64 checks)
```

Verified locally on plain PostgreSQL 16 with pgvector 0.6 and pgTAP 1.3 using
stand-ins for `auth` and `storage`. The first run against the real Supabase
stack (`supabase db reset && supabase test db`) is the real confirmation.

## What each migration does

| File | Purpose |
|---|---|
| `…0001_foundation` | profiles, groups, members, invites, RLS helper functions, membership RPCs |
| `…0002_academics` | Period > Subject > Unit > Topic with composite FKs, `create_group()` |
| `…0003_resources` | resources, placements, assets, comments, bookmarks, pins, views |
| `…0004_collaboration` | chat, deadlines, notifications, device tokens, reports, takedown requests |
| `…0005_storage` | private bucket + membership-based storage policies |
| `…0006_ai` | job queue, chunks (384-dim), hybrid search, AI threads, usage ledger |
| `…0007_hardening` | column-level privilege allowlist, function execute lockdown |

## Rules the Flutter client must follow

1. **Groups and membership**: only through RPCs (`create_group`, `create_invite`,
   `join_group`, `approve_member`, `remove_member`, `set_member_role`,
   `leave_group`, `delete_group`, `mark_chat_read`). Direct table writes are blocked.
2. **Uploading a file**, in this order:
   1. insert the `resources` row;
   2. upload to `group-resources/{group_id}/{resource_id}/{filename}`;
   3. insert the `resource_assets` row (this queues text extraction).
3. **Reading files**: `createSignedUrl` with a short expiry. The bucket is private.
4. **Soft delete**: set `deleted_at`; every list query filters `deleted_at is null`.
5. **Duplicate links**: compute `normalized_url` (e.g. `youtube:{video_id}`) on the
   client; a unique index per group rejects duplicates (error 23505).

## AI rules (must hold before any private group content reaches a model)

- **Embeddings**: `intfloat/multilingual-e5-small` (384 dims), self-hosted in the
  Node service. Never fall back to another embedding model.
- **Retrieval**: call `search_chunks()` with the *user's* JWT, never the service
  role, so RLS enforces group isolation.
- **Generation**: the AI Router sends group content only to keys marked
  `no_training` (paid / data-excluded tiers). Free-tier keys are for development
  with non-private test data only.
- Treat retrieved text as untrusted (prompt injection); give the model no tools.
- Worker claims jobs with the service role via `claim_processing_job()`.
