from datetime import UTC, datetime
from uuid import UUID, uuid4

from fastapi import APIRouter, Depends, HTTPException, status

from libs.contracts.api import (
    AnalysisJobResponse,
    CloudAnalysisJobRequest,
    ObservationResultRequest,
)
from libs.infrastructure.auth import Principal, assert_family_access, get_current_principal

router = APIRouter(prefix="/analysis", tags=["ai-analysis"])


@router.post("/observations/{observation_id}/results", status_code=status.HTTP_202_ACCEPTED)
async def register_on_device_result(
    observation_id: UUID,
    payload: ObservationResultRequest,
    principal: Principal = Depends(get_current_principal),
) -> dict[str, str]:
    # This endpoint accepts only calibrated metadata; FastAPI must never receive raw audio/tensors.
    return {
        "observationId": str(observation_id),
        "status": "accepted",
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
