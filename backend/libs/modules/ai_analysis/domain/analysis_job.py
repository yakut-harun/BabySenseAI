from dataclasses import dataclass, field
from datetime import UTC, datetime
from enum import StrEnum
from uuid import UUID, uuid4

from libs.shared_kernel.errors import DomainError


class AnalysisStatus(StrEnum):
    QUEUED = "queued"
    RUNNING = "running"
    COMPLETED = "completed"
    FAILED = "failed"


@dataclass
class AnalysisJob:
    observation_id: UUID
    family_id: UUID
    child_id: UUID
    consent_id: UUID
    media_checksum: str
    id: UUID = field(default_factory=uuid4)
    status: AnalysisStatus = AnalysisStatus.QUEUED
    created_at: datetime = field(default_factory=lambda: datetime.now(UTC))

    def begin(self) -> None:
        if self.status is not AnalysisStatus.QUEUED:
            raise DomainError("Only queued jobs can begin")
        self.status = AnalysisStatus.RUNNING

    def complete(self) -> None:
        if self.status is not AnalysisStatus.RUNNING:
            raise DomainError("Only running jobs can complete")
        self.status = AnalysisStatus.COMPLETED
