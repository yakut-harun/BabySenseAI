from fastapi import APIRouter, Depends, WebSocket, WebSocketDisconnect

from libs.infrastructure.auth import Principal, get_current_principal
from libs.shared_kernel.config import Settings, get_settings

system_router = APIRouter(tags=["system"])
auth_router = APIRouter(prefix="/auth", tags=["authentication"])


@system_router.get("/health", summary="Liveness probe")
async def health(settings: Settings = Depends(get_settings)) -> dict[str, str]:
    return {"status": "ok", "environment": settings.app_env}


@auth_router.get("/me", response_model=None)
async def current_user(principal: Principal = Depends(get_current_principal)) -> dict:
    return {
        "subject": principal.subject,
        "roles": sorted(principal.roles),
        "familyIds": sorted(principal.family_ids),
    }


@auth_router.get("/oauth-configuration")
async def oauth_configuration(settings: Settings = Depends(get_settings)) -> dict[str, str]:
    """Mobile clients must use Keycloak Authorization Code Flow with PKCE."""
    return {
        "issuer": settings.keycloak_issuer,
        "authorizationEndpoint": f"{settings.keycloak_issuer}/protocol/openid-connect/auth",
        "tokenEndpoint": f"{settings.keycloak_issuer}/protocol/openid-connect/token",
        "grantType": "authorization_code",
        "pkceMethod": "S256",
    }


async def alerts_socket(websocket: WebSocket) -> None:
    # Browsers/mobile clients send tokens through a secure subprotocol in production.
    # This endpoint deliberately carries only alert IDs, never diagnosis or AI evidence.
    await websocket.accept()
    try:
        while True:
            message = await websocket.receive_json()
            if message.get("type") == "resume":
                await websocket.send_json(
                    {"type": "replay-ready", "lastEventId": message.get("lastEventId")}
                )
            elif message.get("type") == "acknowledge":
                await websocket.send_json(
                    {"type": "acknowledged", "alertId": message.get("alertId")}
                )
    except WebSocketDisconnect:
        return
