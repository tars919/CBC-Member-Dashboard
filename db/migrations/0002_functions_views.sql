-- Utility: claim a project atomically and record metric
CREATE OR REPLACE FUNCTION fn_claim_project(p_project_id uuid, p_user_id uuid)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  updated_count integer;
BEGIN
  UPDATE projects
  SET assigned_to = p_user_id, status = 'in_progress'
  WHERE project_id = p_project_id AND assigned_to IS NULL AND status = 'open';

  GET DIAGNOSTICS updated_count = ROW_COUNT;
  IF updated_count = 0 THEN
    RAISE EXCEPTION 'Project % cannot be claimed (already assigned or not open)', p_project_id;
  END IF;

  INSERT INTO engagement_metrics (user_id, action_type, timestamp)
  VALUES (p_user_id, 'project_claimed', now());
END;$$;

-- Review a submission and stamp reviewer
CREATE OR REPLACE FUNCTION fn_review_submission(
  p_submission_id uuid,
  p_status submission_status,
  p_admin_id uuid,
  p_admin_notes text DEFAULT NULL
) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_status = 'pending' THEN
    RAISE EXCEPTION 'Cannot set status back to pending through review function';
  END IF;

  UPDATE submissions
  SET status = p_status,
      reviewed_at = now(),
      reviewed_by = p_admin_id,
      admin_notes = COALESCE(p_admin_notes, admin_notes)
  WHERE submission_id = p_submission_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Submission % not found', p_submission_id;
  END IF;
END;$$;

-- Log an event view
CREATE OR REPLACE FUNCTION fn_log_event_view(p_user_id uuid, p_event_id uuid)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO engagement_metrics (user_id, event_id, action_type, timestamp)
  VALUES (p_user_id, p_event_id, 'event_view', now());
END;$$;

-- Record a login
CREATE OR REPLACE FUNCTION fn_record_login(p_user_id uuid)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO engagement_metrics (user_id, action_type, timestamp)
  VALUES (p_user_id, 'login', now());
END;$$;

-- Allowlist helpers
CREATE OR REPLACE FUNCTION fn_add_to_allowlist(p_email citext, p_intended_role allowlist_role, p_invited_by uuid)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  v_id uuid;
BEGIN
  INSERT INTO email_allowlist (email, intended_role, invited_by, status)
  VALUES (p_email, p_intended_role, p_invited_by, 'pending')
  ON CONFLICT (email) DO UPDATE SET intended_role = EXCLUDED.intended_role, invited_by = EXCLUDED.invited_by, invited_at = now(), status = 'pending'
  RETURNING allowlist_id INTO v_id;
  RETURN v_id;
END;$$;

CREATE OR REPLACE FUNCTION fn_activate_allowlist_email(p_email citext)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  UPDATE email_allowlist SET status = 'active' WHERE email = p_email;
END;$$;

-- Upcoming events for a user considering builder_only
CREATE OR REPLACE FUNCTION fn_upcoming_events_for_user(p_user_id uuid)
RETURNS SETOF events LANGUAGE sql AS $$
  SELECT e.*
  FROM events e
  JOIN users u ON u.user_id = p_user_id
  WHERE e.date_time >= now()
    AND (
      NOT e.builder_only OR u.role IN ('super_admin','admin','builder')
    )
  ORDER BY e.date_time ASC;
$$;

-- =========================
-- VIEWS FOR DASHBOARDS
-- =========================
CREATE OR REPLACE VIEW v_pending_submissions AS
SELECT s.submission_id,
       s.user_id,
       u.name AS user_name,
       u.email AS user_email,
       s.project_id,
       p.title AS project_title,
       s.submission_type,
       s.week_number,
       s.description,
       s.proof_files,
       s.proof_links,
       s.status,
       s.submitted_at
FROM submissions s
LEFT JOIN users u ON u.user_id = s.user_id
LEFT JOIN projects p ON p.project_id = s.project_id
WHERE s.status = 'pending'
ORDER BY s.submitted_at DESC;

CREATE OR REPLACE VIEW v_available_projects AS
SELECT p.*
FROM projects p
WHERE p.status = 'open' AND p.assigned_to IS NULL
ORDER BY COALESCE(p.deadline, now() + interval '100 years') ASC, p.created_at ASC;

CREATE OR REPLACE VIEW v_users_overview AS
SELECT u.user_id,
       u.name,
       u.email,
       u.role,
       u.created_at,
       u.last_active,
       COUNT(DISTINCT s.submission_id) AS total_submissions,
       COUNT(DISTINCT CASE WHEN s.status = 'pending' THEN s.submission_id END) AS pending_submissions,
       COUNT(DISTINCT p.project_id) FILTER (WHERE p.assigned_to = u.user_id) AS projects_assigned
FROM users u
LEFT JOIN submissions s ON s.user_id = u.user_id
LEFT JOIN projects p ON p.assigned_to = u.user_id
GROUP BY u.user_id
ORDER BY u.created_at DESC;

CREATE OR REPLACE VIEW v_metrics_daily_counts AS
SELECT date_trunc('day', timestamp) AS day,
       action_type,
       COUNT(*) AS count
FROM engagement_metrics
GROUP BY day, action_type
ORDER BY day DESC, action_type;

