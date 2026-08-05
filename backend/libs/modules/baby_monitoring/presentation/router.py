from uuid import UUID

from fastapi import APIRouter, Depends

from libs.infrastructure.auth import Principal, assert_family_access, get_current_principal

router = APIRouter(prefix="/monitoring-sessions", tags=["baby-monitoring"])


@router.get("/{session_id}")
async def get_monitoring_session(
    session_id: UUID,
    family_id: UUID,
    principal: Principal = Depends(get_current_principal),
) -> dict[str, str]:
    assert_family_access(principal, str(family_id))
    return {"id": str(session_id), "familyId": str(family_id), "status": "active"}
