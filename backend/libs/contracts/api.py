from datetime import datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator


class ApiModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


class ObservationResultRequest(ApiModel):
    model_version: str = Field(min_length=1, max_length=80)
    feature_schema_version: str = Field(min_length=1, max_length=80)
    label: Literal["hunger", "discomfort", "fussiness", "uncertain"]
    confidence: float = Field(ge=0, le=1)
    abstention_reason: str | None = Field(default=None, max_length=120)
    evidence_codes: list[str] = Field(default_factory=list, max_length=10)

    @field_validator("evidence_codes")
    @classmethod
    def evidence_codes_must_be_safe(cls, codes: list[str]) -> list[str]:
        prohibited = ("raw_audio", "pcm", "tensor", "mfcc", "mel_spectrogram")
        if any(any(term in code.lower() for term in prohibited) for code in codes):
            raise ValueError("Raw media and feature references are not allowed")
        return codes


class CloudAnalysisJobRequest(ApiModel):
    observation_id: UUID
    family_id: UUID
    child_id: UUID
    consent_id: UUID
    media_checksum: str = Field(pattern=r"^[a-f0-9]{64}$")


class AnalysisJobResponse(ApiModel):
    id: UUID
    status: Literal["queued", "running", "completed", "failed"]
    created_at: datetime


class AlertAcknowledgementRequest(ApiModel):
    family_id: UUID
