"""Live positions, stops and daily activity. Points and distances are not touched."""

from alembic import op

revision = "0005"
down_revision = "0004"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("""
        -- Where the distance calculation of a trip stands, so an upload only adds to it.
        ALTER TABLE tracking_sessions ADD COLUMN assessed jsonb;

        -- Derived by services/activity.py, and recalculated when its day or the rules change.
        CREATE TABLE daily_activity (
          engineer_id uuid NOT NULL REFERENCES engineers,
          activity_date date NOT NULL,
          started_at timestamptz,
          ended_at timestamptz,
          travel_seconds integer NOT NULL,
          stopped_seconds integer NOT NULL,
          stop_count integer NOT NULL,
          longest_stop_seconds integer NOT NULL,
          gap_count integer NOT NULL,
          gap_seconds integer NOT NULL,
          repeated_trips integer NOT NULL,
          source_updated_at timestamptz NOT NULL,
          rules text NOT NULL,
          PRIMARY KEY (engineer_id, activity_date)
        );

        CREATE TABLE stops (
          stop_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
          engineer_id uuid NOT NULL REFERENCES engineers,
          session_id uuid NOT NULL REFERENCES tracking_sessions ON DELETE CASCADE,
          activity_date date NOT NULL,
          started_at timestamptz NOT NULL,
          ended_at timestamptz NOT NULL,
          latitude double precision NOT NULL,
          longitude double precision NOT NULL,
          CHECK (ended_at >= started_at)
        );
        CREATE INDEX stops_engineer_day_idx ON stops (engineer_id, activity_date);
        CREATE INDEX stops_session_idx ON stops (session_id);

        -- The squares of about 100 m a trip passed through, to recognise repeated routes.
        CREATE TABLE trip_paths (
          session_id uuid PRIMARY KEY REFERENCES tracking_sessions ON DELETE CASCADE,
          engineer_id uuid NOT NULL REFERENCES engineers,
          started_at timestamptz NOT NULL,
          cells bigint[] NOT NULL,
          repeats_session_id uuid REFERENCES tracking_sessions ON DELETE SET NULL
        );
        CREATE INDEX trip_paths_engineer_idx ON trip_paths (engineer_id, started_at);
        CREATE INDEX trip_paths_repeats_idx ON trip_paths (repeats_session_id);
    """)


def downgrade() -> None:
    op.execute("""
        DROP TABLE trip_paths;
        DROP TABLE stops;
        DROP TABLE daily_activity;
        ALTER TABLE tracking_sessions DROP COLUMN assessed;
    """)
