"""Trip names, trip photos and profile pictures. Existing trips and users need nothing filled in."""

from alembic import op

revision = "0006"
down_revision = "0005"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("""
        -- Without a name, the trip is called after its start: see services/reports.py.
        ALTER TABLE tracking_sessions ADD COLUMN name text
          CHECK (char_length(name) <= 60 AND btrim(name) <> '');

        -- Names the picture's file. A new picture has a new ID.
        ALTER TABLE engineers ADD COLUMN photo_id uuid;

        CREATE TABLE trip_photos (
          -- Made on the phone, so that sending a photo again never adds a second one.
          photo_id uuid PRIMARY KEY,
          session_id uuid NOT NULL REFERENCES tracking_sessions ON DELETE CASCADE,
          engineer_id uuid NOT NULL REFERENCES engineers,
          width integer NOT NULL,
          height integer NOT NULL,
          size_bytes integer NOT NULL,
          uploaded_at timestamptz NOT NULL DEFAULT now(),
          -- The row stays, or a late retry would bring a deleted photo back.
          deleted_at timestamptz
        );
        CREATE INDEX trip_photos_session_idx ON trip_photos (session_id);
    """)


def downgrade() -> None:
    op.execute("""
        DROP TABLE trip_photos;
        ALTER TABLE engineers DROP COLUMN photo_id;
        ALTER TABLE tracking_sessions DROP COLUMN name;
    """)
