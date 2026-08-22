from dataclasses import dataclass
from datetime import datetime
from typing import Protocol
from uuid import UUID


@dataclass(frozen=True)
class InferenceResult:
    label: str
    confidence: float
    abstention_reason: str | None
    evidence_codes: list[str]


class InferencePort(Protocol):
    async def analyze(self, job_id: UUID, object_key: str) -> InferenceResult: ...


class ObjectStoragePort(Protocol):
    async def create_scoped_upload_url(
        self, *, object_key: str, checksum: str, expires_in_seconds: int
    ) -> str: ...


@dataclass(frozen=True)
class OnDeviceResult:
    """One inference the phone already performed, described in metadata only."""

    observation_id: UUID
    family_id: UUID
    baby_id: UUID | None
    model_version: str
    feature_schema_version: str
    label: str
    confidence: float
    abstention_reason: str | None
    evidence_codes: list[str]
    inference_latency_ms: int | None
    observed_at: datetime
    correlation_id: str | None


class OnDeviceResultRepository(Protocol):
    """Stores a prediction the device produced.

    Implementations must be idempotent per observation: the mobile sync queue
    retries after any network failure, including ones that happened after the
    write succeeded, so a replay has to be a success rather than a conflict.
    Returning False for a replay lets the caller tell the two apart without
    making the client's retry fail.
    """

    async def record(self, result: OnDeviceResult) -> bool:
        """Persist [result]. Returns False when it was already stored."""
        ...
