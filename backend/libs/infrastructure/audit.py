import json
from typing import Any
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

SENSITIVE_KEYS = frozenset({"authorization", "token", "password", "audio", "pcm", "tensor"})


def redact(value: Any) -> Any:
    if isinstance(value, dict):
        return {
            key: "[REDACTED]" if key.lower() in SENSITIVE_KEYS else redact(item)
            for key, item in value.items()
        }
    if isinstance(value, list):
        return [redact(item) for item in value]
    return value


async def record_audit(
    session: AsyncSession,
    *,
    action: str,
    resource_type: str,
    resource_id: str,
    actor_id: str | None,
    correlation_id: str | None,
    metadata: dict[str, Any] | None = None,
) -> None:
    record_uuid: UUID | None = None
    try:
        record_uuid = UUID(resource_id)
    except ValueError:
        record_uuid = None

    actor_uuid: UUID | None = None
    if actor_id:
        try:
            actor_uuid = UUID(actor_id)
        except ValueError:
            actor_uuid = None

    correlation_uuid: UUID | None = None
    if correlation_id:
        try:
            correlation_uuid = UUID(correlation_id)
        except ValueError:
            correlation_uuid = None

    await session.execute(
        text(
            """
            INSERT INTO platform.audit_log (
                occurred_at, schema_name, table_name, record_id, operation,
                actor_user_id, correlation_id, new_data
            )
            VALUES (
                now(), 'application', :resource_type, :record_id, :action,
                :actor_user_id, :correlation_id, :new_data::jsonb
            )
            """
        ),
        {
            "resource_type": resource_type,
            "record_id": record_uuid,
            "action": action,
            "actor_user_id": actor_uuid,
            "correlation_id": correlation_uuid,
            "new_data": json.dumps(
                redact(
                    {
                        "resourceId": resource_id,
                        **(metadata or {}),
                    }
                )
            ),
        },
    )
