import hashlib
import json
from datetime import UTC, datetime

from fastapi import HTTPException, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from libs.infrastructure.persistence import IdempotencyRecord


async def claim_idempotency_key(
    request: Request,
    session: AsyncSession,
    *,
    scope: str,
) -> IdempotencyRecord:
    key = request.headers.get("Idempotency-Key")
    if not key:
        raise HTTPException(status_code=400, detail="Idempotency-Key header is required")
    body = await request.body()
    request_hash = hashlib.sha256(body).hexdigest()
    existing = await session.scalar(
        select(IdempotencyRecord).where(
            IdempotencyRecord.scope_key == scope,
            IdempotencyRecord.idempotency_key == key,
        )
    )
    if existing:
        if existing.request_fingerprint != request_hash:
            raise HTTPException(
                status_code=409,
                detail="Idempotency key was used with another request",
            )
        if existing.response_body is not None:
            raise HTTPException(
                status_code=409,
                detail=existing.response_body,
            )
        raise HTTPException(status_code=409, detail="Request is already in progress")
    now = datetime.now(UTC)
    record = IdempotencyRecord(
        scope_key=scope,
        idempotency_key=key,
        request_fingerprint=request_hash,
        expires_at=IdempotencyRecord.default_expiry(),
        created_at=now,
        updated_at=now,
    )
    session.add(record)
    await session.flush()
    return record
