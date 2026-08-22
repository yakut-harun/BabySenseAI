"""Router behaviour for on-device inference results.

The SQL adapter is replaced with an in-memory fake: these tests are about
authorisation, the contract and replay semantics, none of which should need a
running PostgreSQL to verify. The adapter's statements are exercised only by
the integration environment in backend/docker-compose.yml.
"""

from uuid import uuid4

import pytest
from fastapi.testclient import TestClient

from apps.api.main import create_app
from libs.infrastructure.auth import Principal, get_current_principal
from libs.infrastructure.predictions import (
    confidence_band,
    get_on_device_result_repository,
)
from libs.modules.ai_analysis.application.ports import OnDeviceResult

FAMILY_ID = str(uuid4())


class FakeRepository:
    def __init__(self) -> None:
        self.recorded: list[OnDeviceResult] = []

    async def record(self, result: OnDeviceResult) -> bool:
        already = any(
            stored.observation_id == result.observation_id
            and stored.model_version == result.model_version
            for stored in self.recorded
        )
        self.recorded.append(result)
        return not already


def build_client(
    *,
    family_ids: tuple[str, ...] = (FAMILY_ID,),
    roles: tuple[str, ...] = ("parent",),
) -> tuple[TestClient, FakeRepository]:
    app = create_app()
    repository = FakeRepository()

    async def principal() -> Principal:
        return Principal(
            subject="parent-1",
            roles=frozenset(roles),
            family_ids=frozenset(family_ids),
            claims={},
        )

    app.dependency_overrides[get_current_principal] = principal
    app.dependency_overrides[get_on_device_result_repository] = lambda: repository
    return TestClient(app), repository


def payload(**overrides) -> dict:
    body = {
        "model_version": "mobilenetv3_small_cry_v9",
        "feature_schema_version": "logmel-v2-active-window",
        "label": "hunger",
        "confidence": 0.82,
        "evidence_codes": ["on_device_inference"],
    }
    body.update(overrides)
    return body


def post(client: TestClient, observation_id: str, body: dict):
    return client.post(f"/v1/analysis/observations/{observation_id}/results", json=body)


def test_a_predicted_need_is_stored_for_the_family_in_the_token() -> None:
    client, repository = build_client()
    observation_id = str(uuid4())

    response = post(client, observation_id, payload())

    assert response.status_code == 202
    assert response.json()["status"] == "accepted"
    stored = repository.recorded[0]
    assert str(stored.observation_id) == observation_id
    assert str(stored.family_id) == FAMILY_ID
    assert stored.label == "hunger"


def test_not_cry_is_accepted_as_its_own_label() -> None:
    # The device's cry gate rejects a clip confidently; that is not an
    # abstention by the need classifier and must not be recorded as one.
    client, repository = build_client()

    response = post(
        client,
        str(uuid4()),
        payload(label="not_cry", confidence=0.04, abstention_reason="not_a_cry"),
    )

    assert response.status_code == 202
    assert repository.recorded[0].label == "not_cry"
    assert repository.recorded[0].abstention_reason == "not_a_cry"


def test_uncertain_without_a_reason_is_rejected() -> None:
    client, _ = build_client()

    response = post(client, str(uuid4()), payload(label="uncertain", confidence=0.2))

    assert response.status_code == 422


def test_a_predicted_need_with_an_abstention_reason_is_rejected() -> None:
    client, _ = build_client()

    response = post(
        client, str(uuid4()), payload(abstention_reason="low_confidence")
    )

    assert response.status_code == 422


def test_raw_feature_references_are_still_refused() -> None:
    client, _ = build_client()

    response = post(
        client, str(uuid4()), payload(evidence_codes=["mel_spectrogram_uploaded"])
    )

    assert response.status_code == 422


def test_a_replay_of_the_same_observation_succeeds_as_a_duplicate() -> None:
    # The phone retries whenever a request did not complete, including when it
    # failed after the write landed. Answering 409 would wedge its queue.
    client, _ = build_client()
    observation_id = str(uuid4())

    first = post(client, observation_id, payload())
    second = post(client, observation_id, payload())

    assert first.json()["status"] == "accepted"
    assert second.status_code == 202
    assert second.json()["status"] == "duplicate"


def test_a_token_without_a_family_cannot_submit() -> None:
    client, repository = build_client(family_ids=())

    response = post(client, str(uuid4()), payload())

    assert response.status_code == 403
    assert repository.recorded == []


def test_a_token_with_several_families_cannot_submit_ambiguously() -> None:
    client, repository = build_client(family_ids=(FAMILY_ID, str(uuid4())))

    response = post(client, str(uuid4()), payload())

    assert response.status_code == 403
    assert repository.recorded == []


@pytest.mark.parametrize(
    ("confidence", "expected"),
    [(0.9, "high"), (0.75, "high"), (0.6, "medium"), (0.55, "medium"), (0.3, "low")],
)
def test_confidence_band_matches_the_flutter_thresholds(
    confidence: float, expected: str
) -> None:
    assert confidence_band(confidence) == expected
