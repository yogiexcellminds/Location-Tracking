"""Initial schema (architecture document, section 4)."""

from alembic import op

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None

SCHEMA = """
CREATE EXTENSION IF NOT EXISTS postgis;

CREATE TABLE users (
  user_id uuid PRIMARY KEY,
  username text NOT NULL,
  display_name text NOT NULL,
  email text,
  password_hash text,
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','DISABLED')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX users_username_key ON users (lower(username));

CREATE TABLE roles (
  role_id uuid PRIMARY KEY,
  role_code text NOT NULL UNIQUE,
  role_name text NOT NULL
);
INSERT INTO roles VALUES
  (gen_random_uuid(), 'ENGINEER', 'Sales / Service Engineer'),
  (gen_random_uuid(), 'MANAGER', 'Manager'),
  (gen_random_uuid(), 'ADMIN', 'Administrator');

CREATE TABLE user_roles (
  user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  role_id uuid NOT NULL REFERENCES roles,
  PRIMARY KEY (user_id, role_id)
);

CREATE TABLE refresh_tokens (
  token_hash text PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz
);
CREATE INDEX refresh_tokens_user_idx ON refresh_tokens (user_id);

CREATE TABLE regions (
  region_id uuid PRIMARY KEY,
  parent_region_id uuid REFERENCES regions,
  region_code text NOT NULL UNIQUE,
  region_name text NOT NULL,
  status text NOT NULL DEFAULT 'ACTIVE'
);

CREATE TABLE engineers (
  engineer_id uuid PRIMARY KEY,
  user_id uuid NOT NULL UNIQUE REFERENCES users,
  employee_code text NOT NULL UNIQUE,
  engineer_type text NOT NULL CHECK (engineer_type IN ('SALES','SERVICE')),
  region_id uuid REFERENCES regions,
  status text NOT NULL DEFAULT 'ACTIVE'
);

CREATE TABLE devices (
  device_id uuid PRIMARY KEY,
  engineer_id uuid NOT NULL REFERENCES engineers,
  device_key text NOT NULL UNIQUE,
  manufacturer text NOT NULL,
  model text NOT NULL,
  android_version text NOT NULL,
  app_version text NOT NULL,
  registered_at timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz,
  last_sync_at timestamptz,
  battery_percent smallint CHECK (battery_percent BETWEEN 0 AND 100),
  pending_records integer,
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','REVOKED'))
);

CREATE TABLE tracking_sessions (
  session_id uuid PRIMARY KEY,
  engineer_id uuid NOT NULL REFERENCES engineers,
  device_id uuid NOT NULL REFERENCES devices,
  started_at timestamptz NOT NULL,
  ended_at timestamptz,
  interval_seconds integer NOT NULL CHECK (interval_seconds IN (30, 60, 120, 300)),
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','ENDED')),
  CHECK (ended_at IS NULL OR ended_at >= started_at)
);
CREATE INDEX tracking_sessions_engineer_idx ON tracking_sessions (engineer_id);
CREATE INDEX tracking_sessions_device_idx ON tracking_sessions (device_id);
CREATE INDEX tracking_sessions_started_idx ON tracking_sessions (started_at);
CREATE INDEX tracking_sessions_status_idx ON tracking_sessions (status);

CREATE TABLE gps_points (
  location_id uuid PRIMARY KEY,
  client_record_id uuid NOT NULL UNIQUE,
  session_id uuid NOT NULL REFERENCES tracking_sessions,
  engineer_id uuid NOT NULL REFERENCES engineers,
  device_id uuid NOT NULL REFERENCES devices,
  event_time timestamptz NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  latitude double precision NOT NULL CHECK (latitude BETWEEN -90 AND 90),
  longitude double precision NOT NULL CHECK (longitude BETWEEN -180 AND 180),
  geom geography(Point, 4326) GENERATED ALWAYS AS
    (ST_SetSRID(ST_MakePoint(longitude, latitude), 4326)::geography) STORED,
  accuracy_m double precision CHECK (accuracy_m >= 0),
  speed_mps double precision CHECK (speed_mps >= 0),
  bearing_deg double precision,
  altitude_m double precision,
  is_mock boolean NOT NULL DEFAULT false,
  battery_percent smallint CHECK (battery_percent BETWEEN 0 AND 100),
  validation_status text NOT NULL DEFAULT 'PENDING'
    CHECK (validation_status IN ('PENDING','ACCEPTED','REJECTED','LOW_CONFIDENCE')),
  rejection_reason text,
  segment_distance_m double precision NOT NULL DEFAULT 0,
  gap_before boolean NOT NULL DEFAULT false
);
CREATE INDEX gps_points_geom_idx ON gps_points USING gist (geom);
CREATE INDEX gps_points_engineer_time_idx ON gps_points (engineer_id, event_time);
CREATE INDEX gps_points_device_time_idx ON gps_points (device_id, event_time);
CREATE INDEX gps_points_session_idx ON gps_points (session_id, event_time);

CREATE TABLE device_events (
  event_id uuid PRIMARY KEY,
  client_event_id uuid NOT NULL UNIQUE,
  session_id uuid REFERENCES tracking_sessions,
  engineer_id uuid NOT NULL REFERENCES engineers,
  device_id uuid NOT NULL REFERENCES devices,
  event_type text NOT NULL,
  event_time timestamptz NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  detection_source text NOT NULL CHECK (detection_source IN ('CONFIRMED','INFERRED')),
  payload jsonb NOT NULL DEFAULT '{}'
);
CREATE INDEX device_events_engineer_time_idx ON device_events (engineer_id, event_time);
CREATE INDEX device_events_type_idx ON device_events (event_type);
CREATE INDEX device_events_device_idx ON device_events (device_id);

CREATE TABLE app_error_logs (
  error_id uuid PRIMARY KEY,
  client_event_id uuid NOT NULL UNIQUE,
  device_id uuid NOT NULL REFERENCES devices,
  engineer_id uuid NOT NULL REFERENCES engineers,
  occurred_at timestamptz NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  severity text NOT NULL CHECK (severity IN ('INFO','WARNING','ERROR','FATAL')),
  error_code text NOT NULL,
  message text NOT NULL,
  app_version text,
  details jsonb NOT NULL DEFAULT '{}'
);
CREATE INDEX app_error_logs_device_time_idx ON app_error_logs (device_id, occurred_at);

CREATE TABLE sync_batches (
  batch_id uuid PRIMARY KEY,
  device_id uuid NOT NULL REFERENCES devices,
  kind text NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  item_count integer NOT NULL,
  accepted_count integer NOT NULL,
  rejected_count integer NOT NULL,
  status text NOT NULL,
  error_summary text
);
CREATE INDEX sync_batches_device_idx ON sync_batches (device_id, started_at);

CREATE TABLE tracking_alerts (
  alert_id uuid PRIMARY KEY,
  event_id uuid REFERENCES device_events,
  session_id uuid REFERENCES tracking_sessions,
  engineer_id uuid NOT NULL REFERENCES engineers,
  device_id uuid NOT NULL REFERENCES devices,
  alert_type text NOT NULL,
  severity text NOT NULL CHECK (severity IN ('HIGH','MEDIUM')),
  source_type text NOT NULL CHECK (source_type IN ('CONFIRMED','INFERRED')),
  delayed boolean NOT NULL DEFAULT false,
  occurred_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  acknowledged_at timestamptz,
  acknowledged_by uuid REFERENCES users,
  status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','ACKNOWLEDGED'))
);
CREATE INDEX tracking_alerts_engineer_idx ON tracking_alerts (engineer_id, created_at);
CREATE INDEX tracking_alerts_session_idx ON tracking_alerts (session_id);

CREATE TABLE daily_summaries (
  summary_id uuid PRIMARY KEY,
  engineer_id uuid NOT NULL REFERENCES engineers,
  device_id uuid NOT NULL REFERENCES devices,
  summary_date date NOT NULL,
  total_distance_m double precision NOT NULL,
  valid_points integer NOT NULL,
  rejected_points integer NOT NULL,
  expected_intervals integer NOT NULL,
  successful_intervals integer NOT NULL,
  algorithm_version text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (engineer_id, device_id, summary_date)
);
CREATE INDEX daily_summaries_date_idx ON daily_summaries (summary_date);

CREATE TABLE app_configuration (
  config_id uuid PRIMARY KEY,
  config_key text NOT NULL UNIQUE,
  config_value jsonb NOT NULL,
  effective_from timestamptz NOT NULL DEFAULT now(),
  updated_by uuid REFERENCES users,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE audit_logs (
  audit_id uuid PRIMARY KEY,
  actor_user_id uuid REFERENCES users,
  action text NOT NULL,
  entity_type text NOT NULL,
  entity_id text,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  ip_address text,
  details jsonb NOT NULL DEFAULT '{}'
);
CREATE INDEX audit_logs_time_idx ON audit_logs (occurred_at);
"""

TABLES = (
    "audit_logs app_configuration daily_summaries tracking_alerts sync_batches app_error_logs "
    "device_events gps_points tracking_sessions devices engineers regions refresh_tokens "
    "user_roles roles users"
).split()


def upgrade() -> None:
    op.execute(SCHEMA)


def downgrade() -> None:
    op.execute(f"DROP TABLE {', '.join(TABLES)}")
