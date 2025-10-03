# CBC Member Dashboard

This repository contains the schema and workflows for an Admin/User dashboard to manage users, events, projects, submissions, and engagement metrics.

## Quick Start (Postgres via Docker)

1. Start Postgres
   ```bash
   docker compose up -d db
   ```

2. Apply migrations
   ```bash
   chmod +x ./scripts/db_apply.sh
   DB_PASSWORD=app ./scripts/db_apply.sh
   ```

Default credentials in `docker-compose.yml`:
- DB: `app`
- USER: `app`
- PASSWORD: `app`
- HOST: `localhost`
- PORT: `5432`

## Schema Overview

Defined in `db/migrations/0001_init.sql`:
- Users, Events, Projects, Submissions, Engagement Metrics, Email Allowlist
- Strong enums for roles and statuses
- Constraints and triggers for consistency

Helper functions and views in `db/migrations/0002_functions_views.sql`:
- `fn_claim_project`, `fn_review_submission`, `fn_log_event_view`, `fn_record_login`
- Admin/user dashboard views (`v_pending_submissions`, `v_available_projects`, etc.)

## Common Operations

Claim a project:
```sql
SELECT fn_claim_project('<project_id>', '<user_id>');
```

Review a submission:
```sql
SELECT fn_review_submission('<submission_id>', 'approved', '<admin_id>', 'Looks good');
```

Upcoming events for a user:
```sql
SELECT * FROM fn_upcoming_events_for_user('<user_id>');
```

Record login:
```sql
SELECT fn_record_login('<user_id>');
```

## Data Flow Mapping

The database functions and views support the flows described in `docs`:
- Allowlist invite → signup → role assignment
- User dashboard: projects, events (builder-only respected), weekly submissions
- Admin dashboard: manage users, events, projects, review submissions, analytics

## Migrations

Place new SQL files in `db/migrations` with incremental numbering, then run `scripts/db_apply.sh`.

