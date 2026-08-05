from uuid import UUID

from fastapi import APIRouter, Depends

from libs.infrastructure.auth import Principal, assert_family_access, get_current_principal

router = APIRouter(prefix="/families", tags=["identity-family"])


@router.get("/{family_id}")
async def get_family(
    family_id: UUID,
    principal: Principal = Depends(get_current_principal),
) -> dict[str, str]:
    assert_family_access(principal, str(family_id))
    return {"id": str(family_id), "status": "authorized"}
