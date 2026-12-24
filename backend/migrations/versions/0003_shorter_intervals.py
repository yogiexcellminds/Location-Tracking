"""Allow a location every 5 and 10 seconds."""

from alembic import op

revision = "0003"
down_revision = "0002"
branch_labels = None
depends_on = None

NAME = "tracking_sessions_interval_seconds_check"


def upgrade() -> None:
    op.execute(f"""
        ALTER TABLE tracking_sessions DROP CONSTRAINT {NAME};
        ALTER TABLE tracking_sessions ADD CONSTRAINT {NAME}
          CHECK (interval_seconds IN (5, 10, 30, 60, 120, 300));
    """)


def downgrade() -> None:
    # NOT VALID keeps trips that were already recorded at a shorter interval.
    op.execute(f"""
        ALTER TABLE tracking_sessions DROP CONSTRAINT {NAME};
        ALTER TABLE tracking_sessions ADD CONSTRAINT {NAME}
          CHECK (interval_seconds IN (30, 60, 120, 300)) NOT VALID;
    """)
