from uuid import UUID

from fastapi import APIRouter, Depends

from libs.infrastructure.auth import Principal, assert_family_access, get_current_principal

router = APIRouter(prefix="/reports", tags=["reporting"])


@router.get("/daily-summary/{child_id}")
async def get_daily_summary(
    child_id: UUID,
    family_id: UUID,
    principal: Principal = Depends(get_current_principal),
) -> dict[str, str]:
    assert_family_access(principal, str(family_id))
    return {"childId": str(child_id), "familyId": str(family_id), "status": "projection-pending"}
