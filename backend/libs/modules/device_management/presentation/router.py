from uuid import UUID

from fastapi import APIRouter, Depends

from libs.infrastructure.auth import Principal, assert_family_access, get_current_principal

router = APIRouter(prefix="/devices", tags=["device-management"])


@router.get("/{device_id}")
async def get_device(
    device_id: UUID,
    family_id: UUID,
    principal: Principal = Depends(get_current_principal),
) -> dict[str, str]:
    assert_family_access(principal, str(family_id))
    return {"id": str(device_id), "status": "registered"}
