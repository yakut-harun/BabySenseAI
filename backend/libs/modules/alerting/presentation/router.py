from uuid import UUID

from fastapi import APIRouter, Depends

from libs.contracts.api import AlertAcknowledgementRequest
from libs.infrastructure.auth import Principal, assert_family_access, get_current_principal

router = APIRouter(prefix="/alerts", tags=["alerting"])


@router.get("/{alert_id}")
async def get_alert(
    alert_id: UUID,
    family_id: UUID,
    principal: Principal = Depends(get_current_principal),
) -> dict[str, str]:
    assert_family_access(principal, str(family_id))
    return {"id": str(alert_id), "status": "open"}


@router.post("/{alert_id}/acknowledgements")
async def acknowledge_alert(
    alert_id: UUID,
    payload: AlertAcknowledgementRequest,
    principal: Principal = Depends(get_current_principal),
) -> dict[str, str]:
    assert_family_access(principal, str(payload.family_id))
    return {"id": str(alert_id), "status": "acknowledged", "actorId": principal.subject}
