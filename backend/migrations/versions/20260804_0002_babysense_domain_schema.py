"""Apply BabySense domain schema and retire legacy public platform tables."""

from alembic import op

from libs.infrastructure.sql_migrations import apply_domain_schema
from libs.shared_kernel.config import get_settings

revision = "20260804_0002"
down_revision = "20260803_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("DROP TABLE IF EXISTS idempotency_records CASCADE")
    op.execute("DROP TABLE IF EXISTS audit_records CASCADE")
    op.execute("DROP TABLE IF EXISTS inbox CASCADE")
    op.execute("DROP TABLE IF EXISTS outbox CASCADE")
    apply_domain_schema(get_settings().database_url)


def downgrade() -> None:
    op.execute("DROP SCHEMA IF EXISTS ai_platform CASCADE")
    op.execute("DROP SCHEMA IF EXISTS alerting CASCADE")
    op.execute("DROP SCHEMA IF EXISTS monitoring CASCADE")
    op.execute("DROP SCHEMA IF EXISTS device_management CASCADE")
    op.execute("DROP SCHEMA IF EXISTS identity CASCADE")
    op.execute("DROP SCHEMA IF EXISTS platform CASCADE")
