from datetime import UTC, datetime

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from libs.infrastructure.persistence import InboxRecord, OutboxRecord
from libs.shared_kernel.events import IntegrationEvent


async def stage_event(session: AsyncSession, event: IntegrationEvent) -> None:
    """Persist event in the caller's aggregate transaction."""
    session.add(
        OutboxRecord(
            id=event.event_id,
            aggregate_type=event.event_type.rsplit(".", 1)[0],
            aggregate_id=event.aggregate_id,
            event_type=event.event_type,
            schema_version=event.schema_version,
            payload=event.payload,
            data_classification=event.data_classification,
            correlation_id=event.correlation_id,
            causation_id=event.causation_id,
            occurred_at=event.occurred_at,
        )
    )


async def claim_event(session: AsyncSession, event_id, consumer_name: str) -> bool:
    seen = await session.scalar(
        select(InboxRecord).where(
            InboxRecord.event_id == event_id,
            InboxRecord.consumer_name == consumer_name,
        )
    )
    if seen:
        return False
    session.add(InboxRecord(event_id=event_id, consumer_name=consumer_name))
    return True


async def mark_published(session: AsyncSession, record: OutboxRecord) -> None:
    record.publish_attempts += 1
    record.published_at = datetime.now(UTC)
