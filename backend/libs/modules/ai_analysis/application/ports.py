from dataclasses import dataclass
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
