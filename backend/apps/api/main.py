from contextlib import asynccontextmanager

from fastapi import FastAPI

from apps.api.exceptions import install_exception_handlers
from apps.api.middleware import CorrelationIdMiddleware
from apps.api.routes import alerts_socket, auth_router, system_router
from libs.modules.ai_analysis.presentation.router import router as ai_router
from libs.modules.alerting.presentation.router import router as alert_router
from libs.modules.baby_monitoring.presentation.router import router as monitoring_router
from libs.modules.device_management.presentation.router import router as device_router
from libs.modules.identity_family.presentation.router import router as family_router
from libs.modules.reporting.presentation.router import router as reporting_router
from libs.shared_kernel.config import get_settings


@asynccontextmanager
async def lifespan(_: FastAPI):
    yield


def create_app() -> FastAPI:
    settings = get_settings()
    app = FastAPI(
        title=settings.app_name,
        version="0.1.0",
        openapi_url="/openapi.json",
        docs_url="/docs",
        redoc_url="/redoc",
        lifespan=lifespan,
        swagger_ui_oauth2_redirect_url="/docs/oauth2-redirect",
        openapi_tags=[
            {"name": "authentication", "description": "OIDC resource-server endpoints."},
            {"name": "ai-analysis", "description": "Consent-gated AI metadata and cloud jobs."},
        ],
    )
    app.add_middleware(CorrelationIdMiddleware)
    install_exception_handlers(app)
    app.include_router(system_router)
    app.include_router(auth_router, prefix=settings.api_v1_prefix)
    app.include_router(family_router, prefix=settings.api_v1_prefix)
    app.include_router(monitoring_router, prefix=settings.api_v1_prefix)
    app.include_router(ai_router, prefix=settings.api_v1_prefix)
    app.include_router(alert_router, prefix=settings.api_v1_prefix)
    app.include_router(device_router, prefix=settings.api_v1_prefix)
    app.include_router(reporting_router, prefix=settings.api_v1_prefix)
    app.websocket("/v1/ws/alerts")(alerts_socket)
    return app


app = create_app()
