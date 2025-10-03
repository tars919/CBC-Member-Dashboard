-- Enable required extensions
CREATE EXTENSION IF NOT EXISTS pgcrypto; -- for gen_random_uuid()
CREATE EXTENSION IF NOT EXISTS citext;   -- for case-insensitive text (emails)

-- =========================
-- ENUM TYPES
-- =========================
DO $$ BEGIN
  CREATE TYPE user_role AS ENUM ('super_admin','admin','builder','general');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE event_type AS ENUM ('workshop','meeting','general_event');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE project_status AS ENUM ('open','in_progress','completed');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE submission_type AS ENUM ('weekly_deliverable','project_submission');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE submission_status AS ENUM ('pending','approved','needs_revision');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE action_type AS ENUM ('login','submission','event_view','project_claimed');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE allowlist_status AS ENUM ('pending','active');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE allowlist_role AS ENUM ('admin','builder','general');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- =========================
-- TABLES
-- =========================
CREATE TABLE IF NOT EXISTS users (
  user_id       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email         citext NOT NULL UNIQUE,
  name          text NOT NULL,
  major         text,
  year          smallint,
  interests     text[] NOT NULL DEFAULT '{}',
  role          user_role NOT NULL DEFAULT 'general',
  created_at    timestamptz NOT NULL DEFAULT now(),
  last_active   timestamptz
);

CREATE TABLE IF NOT EXISTS events (
  event_id     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title        text NOT NULL,
  description  text,
  date_time    timestamptz NOT NULL,
  location     text,
  type         event_type NOT NULL,
  builder_only boolean NOT NULL DEFAULT false,
  created_by   uuid NOT NULL REFERENCES users(user_id) ON DELETE RESTRICT,
  created_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS projects (
  project_id   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title        text NOT NULL,
  description  text,
  deadline     timestamptz,
  status       project_status NOT NULL DEFAULT 'open',
  assigned_to  uuid REFERENCES users(user_id) ON DELETE SET NULL,
  created_by   uuid NOT NULL REFERENCES users(user_id) ON DELETE RESTRICT,
  created_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS submissions (
  submission_id   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         uuid NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
  project_id      uuid REFERENCES projects(project_id) ON DELETE SET NULL,
  submission_type submission_type NOT NULL,
  week_number     integer,
  description     text,
  proof_files     text[] NOT NULL DEFAULT '{}',
  proof_links     text[] NOT NULL DEFAULT '{}',
  status          submission_status NOT NULL DEFAULT 'pending',
  admin_notes     text,
  submitted_at    timestamptz NOT NULL DEFAULT now(),
  reviewed_at     timestamptz,
  reviewed_by     uuid REFERENCES users(user_id) ON DELETE RESTRICT,
  CONSTRAINT submissions_type_project_check CHECK (
    (submission_type = 'weekly_deliverable' AND project_id IS NULL AND week_number IS NOT NULL) OR
    (submission_type = 'project_submission' AND project_id IS NOT NULL AND week_number IS NULL)
  ),
  CONSTRAINT submissions_review_state_check CHECK (
    (status = 'pending' AND reviewed_by IS NULL AND reviewed_at IS NULL) OR
    (status <> 'pending' AND reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL)
  )
);

CREATE TABLE IF NOT EXISTS engagement_metrics (
  metric_id     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
  event_id      uuid REFERENCES events(event_id) ON DELETE SET NULL,
  submission_id uuid REFERENCES submissions(submission_id) ON DELETE SET NULL,
  action_type   action_type NOT NULL,
  timestamp     timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS email_allowlist (
  allowlist_id   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email          citext NOT NULL,
  intended_role  allowlist_role NOT NULL,
  invited_by     uuid REFERENCES users(user_id) ON DELETE SET NULL,
  invited_at     timestamptz NOT NULL DEFAULT now(),
  status         allowlist_status NOT NULL DEFAULT 'pending'
);

-- =========================
-- INDEXES & CONSTRAINTS
-- =========================
-- Case-insensitive unique emails are handled by citext UNIQUE
CREATE UNIQUE INDEX IF NOT EXISTS email_allowlist_email_unique ON email_allowlist(email);
CREATE UNIQUE INDEX IF NOT EXISTS email_allowlist_email_active_unique ON email_allowlist(email) WHERE status = 'active';

-- Foreign key helper indexes
CREATE INDEX IF NOT EXISTS idx_events_created_by ON events(created_by);
CREATE INDEX IF NOT EXISTS idx_projects_created_by ON projects(created_by);
CREATE INDEX IF NOT EXISTS idx_projects_assigned_to ON projects(assigned_to);
CREATE INDEX IF NOT EXISTS idx_submissions_user ON submissions(user_id);
CREATE INDEX IF NOT EXISTS idx_submissions_project ON submissions(project_id);
CREATE INDEX IF NOT EXISTS idx_submissions_status ON submissions(status);
CREATE INDEX IF NOT EXISTS idx_submissions_submitted_at ON submissions(submitted_at);
CREATE INDEX IF NOT EXISTS idx_metrics_user_time ON engagement_metrics(user_id, timestamp);
CREATE INDEX IF NOT EXISTS idx_metrics_action_time ON engagement_metrics(action_type, timestamp);

-- Domain indexes
CREATE INDEX IF NOT EXISTS idx_events_datetime ON events(date_time);
CREATE INDEX IF NOT EXISTS idx_events_builder_only ON events(builder_only);
CREATE INDEX IF NOT EXISTS idx_projects_status ON projects(status);

-- GIN index for array containment searches on interests
CREATE INDEX IF NOT EXISTS idx_users_interests_gin ON users USING GIN (interests);

-- Prevent duplicate weekly deliverables per user per week
CREATE UNIQUE INDEX IF NOT EXISTS submissions_weekly_unique ON submissions(user_id, week_number)
WHERE submission_type = 'weekly_deliverable';

-- =========================
-- TRIGGERS
-- =========================
-- Auto-update reviewed_at when status transitions to non-pending
CREATE OR REPLACE FUNCTION trg_set_reviewed_fields()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.status <> 'pending' AND (OLD.status IS NULL OR OLD.status = 'pending') THEN
    NEW.reviewed_at := COALESCE(NEW.reviewed_at, now());
    IF NEW.reviewed_by IS NULL THEN
      RAISE EXCEPTION 'reviewed_by must be set when marking submission reviewed';
    END IF;
  END IF;
  RETURN NEW;
END;$$;

DROP TRIGGER IF EXISTS set_reviewed_fields ON submissions;
CREATE TRIGGER set_reviewed_fields
BEFORE UPDATE ON submissions
FOR EACH ROW
EXECUTE FUNCTION trg_set_reviewed_fields();

-- Auto-set project status when assigned_to becomes non-null
CREATE OR REPLACE FUNCTION trg_projects_set_in_progress()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.assigned_to IS NOT NULL AND (OLD.assigned_to IS DISTINCT FROM NEW.assigned_to) THEN
    NEW.status := 'in_progress';
  END IF;
  RETURN NEW;
END;$$;

DROP TRIGGER IF EXISTS projects_set_in_progress ON projects;
CREATE TRIGGER projects_set_in_progress
BEFORE UPDATE ON projects
FOR EACH ROW
EXECUTE FUNCTION trg_projects_set_in_progress();

-- Update last_active when a login metric is recorded
CREATE OR REPLACE FUNCTION trg_update_last_active()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.action_type = 'login' THEN
    UPDATE users SET last_active = NEW.timestamp WHERE user_id = NEW.user_id;
  END IF;
  RETURN NEW;
END;$$;

DROP TRIGGER IF EXISTS update_last_active_on_metric ON engagement_metrics;
CREATE TRIGGER update_last_active_on_metric
AFTER INSERT ON engagement_metrics
FOR EACH ROW
EXECUTE FUNCTION trg_update_last_active();

