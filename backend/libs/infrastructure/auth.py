from dataclasses import dataclass
from functools import lru_cache
from typing import Any

import jwt
from fastapi import Depends, HTTPException, Security
from fastapi.security import OAuth2AuthorizationCodeBearer
from jwt import PyJWKClient

from libs.shared_kernel.config import Settings, get_settings

_settings = get_settings()
bearer_scheme = OAuth2AuthorizationCodeBearer(
    authorizationUrl=f"{_settings.keycloak_issuer}/protocol/openid-connect/auth",
    tokenUrl=f"{_settings.keycloak_issuer}/protocol/openid-connect/token",
    refreshUrl=f"{_settings.keycloak_issuer}/protocol/openid-connect/token",
    scopes={"openid": "OpenID Connect identity", "profile": "User profile"},
    auto_error=False,
)


@dataclass(frozen=True)
class Principal:
    subject: str
    roles: frozenset[str]
    family_ids: frozenset[str]
    claims: dict[str, Any]


@lru_cache
def _jwks_client(url: str) -> PyJWKClient:
    return PyJWKClient(url, cache_keys=True)


def decode_access_token(token: str, settings: Settings) -> dict[str, Any]:
    signing_key = _jwks_client(settings.keycloak_jwks_url).get_signing_key_from_jwt(token)
    return jwt.decode(
        token,
        signing_key.key,
        algorithms=["RS256"],
        audience=settings.keycloak_audience,
        issuer=settings.keycloak_issuer,
    )


async def get_current_principal(
    credentials: str | None = Security(bearer_scheme),
    settings: Settings = Depends(get_settings),
) -> Principal:
    if credentials is None:
        raise HTTPException(status_code=401, detail="Missing bearer token")
    try:
        claims = decode_access_token(credentials, settings)
    except jwt.PyJWTError as exc:
        raise HTTPException(status_code=401, detail="Invalid access token") from exc

    roles = claims.get("realm_access", {}).get("roles", [])
    family_ids = claims.get("family_ids", [])
    return Principal(
        subject=claims["sub"],
        roles=frozenset(roles),
        family_ids=frozenset(family_ids),
        claims=claims,
    )


def require_roles(*roles: str):
    async def checker(principal: Principal = Depends(get_current_principal)) -> Principal:
        if not principal.roles.intersection(roles):
            raise HTTPException(status_code=403, detail="Required role is missing")
        return principal

    return checker


def assert_family_access(principal: Principal, family_id: str) -> None:
    if "admin" not in principal.roles and family_id not in principal.family_ids:
        raise HTTPException(status_code=403, detail="Family scope access denied")
