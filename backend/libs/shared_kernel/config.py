from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    app_env: str = "development"
    app_name: str = "BabySense AI API"
    api_v1_prefix: str = "/v1"
    database_url: str = "postgresql+asyncpg://babysense:babysense@localhost:5432/babysense"
    redis_url: str = "redis://localhost:6379/0"
    celery_broker_url: str = "redis://localhost:6379/1"
    celery_result_backend: str = "redis://localhost:6379/2"
    keycloak_issuer: str = "http://localhost:8080/realms/babysense"
    keycloak_jwks_url: str = (
        "http://localhost:8080/realms/babysense/protocol/openid-connect/certs"
    )
    keycloak_audience: str = "babysense-api"
    rate_limit_per_minute: int = 120
    log_level: str = "INFO"

    model_config = SettingsConfigDict(env_file=".env", extra="ignore")


@lru_cache
def get_settings() -> Settings:
    return Settings()
