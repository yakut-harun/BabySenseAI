from datetime import UTC, datetime
from uuid import UUID, uuid4

from fastapi import APIRouter, Depends, HTTPException, Request, status

from libs.contracts.api import (
    AnalysisJobResponse,
    CloudAnalysisJobRequest,
    ObservationResultRequest,
)
from libs.infrastructure.auth import Principal, assert_family_access, get_current_principal
from libs.infrastructure.predictions import (
    SqlOnDeviceResultRepository,
    get_on_device_result_repository,
)
from libs.modules.ai_analysis.application.ports import OnDeviceResult

router = APIRouter(prefix="/analysis", tags=["ai-analysis"])


def resolve_family(principal: Principal) -> UUID:
    """The family a result belongs to, taken from the token rather than the body.

    Letting the client name the family would make the write authorisable only
    by comparing two client-supplied values. Tokens carry the families a user
    actually belongs to, so a result can only ever land in one of those.
    """
    if len(principal.family_ids) != 1:
        raise HTTPException(
            status_code=403,
            detail="Token must carry exactly one family to submit a result",
        )
    family_id = next(iter(principal.family_ids))
    assert_family_access(principal, family_id)
    try:
        return UUID(family_id)
    except ValueError as exc:
        raise HTTPException(status_code=403, detail="Family claim is not a UUID") from exc


@router.post("/observations/{observation_id}/results", status_code=status.HTTP_202_ACCEPTED)
async def register_on_device_result(
    observation_id: UUID,
    payload: ObservationResultRequest,
    request: Request,
    principal: Principal = Depends(get_current_principal),
    repository: SqlOnDeviceResultRepository = Depends(get_on_device_result_repository),
) -> dict[str, str]:
    # This endpoint accepts only calibrated metadata; FastAPI must never receive raw audio/tensors.
    family_id = resolve_family(principal)

    stored = await repository.record(
        OnDeviceResult(
            observation_id=observation_id,
            family_id=family_id,
            baby_id=payload.baby_id,
            model_version=payload.model_version,
            feature_schema_version=payload.feature_schema_version,
            label=payload.label,
            confidence=payload.confidence,
            abstention_reason=payload.abstention_reason,
            evidence_codes=payload.evidence_codes,
            inference_latency_ms=payload.inference_latency_ms,
            observed_at=datetime.now(UTC),
            correlation_id=request.headers.get("X-Correlation-ID"),
        )
    )

    # A replay is a success, not a conflict. The phone retries whenever a
    # request failed to complete, including when it failed after the write
    # landed, and answering 409 there would wedge its queue forever.
    return {
        "observationId": str(observation_id),
        "status": "accepted" if stored else "duplicate",
        "receivedBy": principal.subject,
        "label": payload.label,
    }


@router.post("/jobs", response_model=AnalysisJobResponse, status_code=status.HTTP_202_ACCEPTED)
async def create_cloud_analysis_job(
    payload: CloudAnalysisJobRequest,
    principal: Principal = Depends(get_current_principal),
) -> AnalysisJobResponse:
    assert_family_access(principal, str(payload.family_id))
    consent_ids = set(principal.claims.get("cloud_analysis_consent_ids", []))
    if str(payload.consent_id) not in consent_ids and "admin" not in principal.roles:
        raise HTTPException(status_code=403, detail="Active cloud-analysis consent is required")
    return AnalysisJobResponse(
        id=uuid4(),
        status="queued",
        created_at=datetime.now(UTC),
    )


@router.get("/models/active")
async def active_model() -> dict[str, str]:
    return {
        "modelVersion": "pending-approval",
        "featureSchemaVersion": "v1",
        "rolloutCohort": "none",
        "minimumAppVersion": "0.1.0",
    }
