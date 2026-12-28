"""How the engineer travels, and routes placed on roads and paths. Points are not touched."""

from alembic import op

revision = "0004"
down_revision = "0003"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("""
        -- Null for trips from app versions that did not ask. Those are not matched.
        ALTER TABLE tracking_sessions ADD COLUMN travel_mode text
          CONSTRAINT tracking_sessions_travel_mode_check
          CHECK (travel_mode IN ('WALKING', 'RUNNING', 'DRIVING'));

        CREATE TABLE route_matches (
          session_id uuid PRIMARY KEY REFERENCES tracking_sessions ON DELETE CASCADE,
          status text NOT NULL DEFAULT 'PENDING' CHECK
            (status IN ('PENDING', 'MATCHED', 'PARTLY_MATCHED', 'NOT_MATCHED', 'FAILED')),
          is_final boolean NOT NULL DEFAULT false,
          matched_distance_m double precision NOT NULL DEFAULT 0,
          route_distance_m double precision NOT NULL DEFAULT 0,
          settled_until timestamptz,
          error text,
          engine_version text,
          map_data_at timestamptz,
          matched_at timestamptz,
          -- The queue: waiting if next_attempt_at is set.
          next_attempt_at timestamptz DEFAULT now(),
          rematch_from timestamptz,
          revision integer NOT NULL DEFAULT 1,
          attempts integer NOT NULL DEFAULT 0,
          locked_until timestamptz,
          created_at timestamptz NOT NULL DEFAULT now(),
          updated_at timestamptz NOT NULL DEFAULT now()
        );
        CREATE INDEX route_matches_waiting_idx ON route_matches (next_attempt_at)
          WHERE next_attempt_at IS NOT NULL;

        CREATE TABLE route_pieces (
          piece_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
          session_id uuid NOT NULL REFERENCES route_matches ON DELETE CASCADE,
          kind text NOT NULL CHECK (kind IN ('MATCHED', 'GPS')),
          starts_at timestamptz NOT NULL,
          ends_at timestamptz NOT NULL,
          distance_m double precision NOT NULL,
          geom geography(LineString, 4326) NOT NULL,
          CHECK (ends_at >= starts_at)
        );
        CREATE INDEX route_pieces_session_idx ON route_pieces (session_id, starts_at);
        CREATE INDEX route_pieces_geom_idx ON route_pieces USING gist (geom);
    """)


def downgrade() -> None:
    op.execute("""
        DROP TABLE route_pieces;
        DROP TABLE route_matches;
        ALTER TABLE tracking_sessions DROP COLUMN travel_mode;
    """)
