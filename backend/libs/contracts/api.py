from datetime import datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

# Labels that assert a care need, and labels that decline to.
PREDICTED_NEEDS = ("hunger", "discomfort", "fussiness")
NON_COMMITTAL_LABELS = ("uncertain", "not_cry", "cry_detected")


class ApiModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


class ObservationResultRequest(ApiModel):
    """Calibrated metadata from an on-device inference. Never raw audio.

    Three labels decline to name a care need, and they decline for different
    reasons that the telemetry has to keep apart. `not_cry` means the open-set
    gate confidently rejected the clip. `cry_detected` means the gate accepted
    it and no need was claimed, because the need classifier is disabled by
    default (docs/MODEL_CARD.md). `uncertain` means a model ran and abstained.
    Collapsing any of them into `uncertain` records an abstention that never
    happened and poisons the calibration figures built on this table.
    """

    model_version: str = Field(min_length=1, max_length=80)
    feature_schema_version: str = Field(min_length=1, max_length=80)
    label: Literal[
        "hunger", "discomfort", "fussiness", "uncertain", "not_cry", "cry_detected"
    ]
    confidence: float = Field(ge=0, le=1)
    abstention_reason: str | None = Field(default=None, max_length=120)
    evidence_codes: list[str] = Field(default_factory=list, max_length=10)
    baby_id: UUID | None = None
    inference_latency_ms: int | None = Field(default=None, ge=0)

    @field_validator("evidence_codes")
    @classmethod
    def evidence_codes_must_be_safe(cls, codes: list[str]) -> list[str]:
        prohibited = ("raw_audio", "pcm", "tensor", "mfcc", "mel_spectrogram")
        if any(any(term in code.lower() for term in prohibited) for code in codes):
            raise ValueError("Raw media and feature references are not allowed")
        return codes

    @model_validator(mode="after")
    def abstention_reason_matches_label(self) -> "ObservationResultRequest":
        # Mirrors the CHECK on ai_platform.predictions, so a malformed result is
        # refused at the edge with a 422 the client can act on instead of
        # failing as a 500 at insert time.
        needs_reason = self.label in NON_COMMITTAL_LABELS
        if needs_reason and not self.abstention_reason:
            raise ValueError(f"{self.label} requires an abstention_reason")
        if not needs_reason and self.abstention_reason:
            raise ValueError("abstention_reason is only valid without a predicted need")
        return self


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
