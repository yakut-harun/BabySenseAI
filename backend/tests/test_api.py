from fastapi.testclient import TestClient

from apps.api.main import create_app


def test_health_returns_service_status() -> None:
    response = TestClient(create_app()).get("/health")

    assert response.status_code == 200
    assert response.json()["status"] == "ok"
    assert "X-Correlation-ID" in response.headers


def test_openapi_publishes_oauth2_authorization_code_scheme() -> None:
    schema = TestClient(create_app()).get("/openapi.json").json()

    schemes = schema["components"]["securitySchemes"]
    assert any(item["type"] == "oauth2" for item in schemes.values())


def test_v1_module_routes_are_registered() -> None:
    schema = TestClient(create_app()).get("/openapi.json").json()
    paths = schema["paths"]

    assert "/v1/analysis/jobs" in paths
    assert "/v1/families/{family_id}" in paths
    assert "/v1/monitoring-sessions/{session_id}" in paths
    assert "/v1/alerts/{alert_id}" in paths
    assert "/v1/devices/{device_id}" in paths
    assert "/v1/reports/daily-summary/{child_id}" in paths
