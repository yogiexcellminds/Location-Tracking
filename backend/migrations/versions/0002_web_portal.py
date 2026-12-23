"""Manager scope and the indexes the web portal's searches use."""

from alembic import op

revision = "0002"
down_revision = "0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("""
        CREATE TABLE manager_regions (
          user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
          region_id uuid NOT NULL REFERENCES regions,
          PRIMARY KEY (user_id, region_id)
        );
        CREATE INDEX engineers_region_idx ON engineers (region_id);
        CREATE INDEX tracking_alerts_occurred_idx ON tracking_alerts (occurred_at);
        CREATE INDEX device_events_time_idx ON device_events (event_time);
        CREATE INDEX app_error_logs_time_idx ON app_error_logs (occurred_at);
    """)


def downgrade() -> None:
    op.execute("""
        DROP INDEX app_error_logs_time_idx;
        DROP INDEX device_events_time_idx;
        DROP INDEX tracking_alerts_occurred_idx;
        DROP INDEX engineers_region_idx;
        DROP TABLE manager_regions;
    """)
