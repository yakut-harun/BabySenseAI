"""The payloads the Flutter app actually sends must satisfy this contract.

`backend/tests/fixtures/on_device_payloads.json` is generated from the Dart
code by `tool/dump_sync_contract_fixture.dart`, and
`test/sync_contract_fixture_test.dart` fails when the committed copy is stale.
The two sides drifted apart once already — Dart sent `notCry`, the contract
spelled it `not_cry`, and the 422 wedged the mobile sync queue behind a record
it retried forever. This closes that loop from the other end.
"""

import json
from pathlib import Path
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient

from libs.contracts.api import ObservationResultRequest
from tests.test_on_device_results import build_client

FIXTURE = Path(__file__).parent / "fixtures" / "on_device_payloads.json"


def load_payloads() -> list[dict]:
    return json.loads(FIXTURE.read_text(encoding="utf-8"))


def test_the_fixture_covers_every_label_the_device_can_produce() -> None:
    labels = {payload["label"] for payload in load_payloads()}

    assert labels == {
        "hunger",
        "discomfort",
        "fussiness",
        "uncertain",
        "not_cry",
        "cry_detected",
    }


@pytest.mark.parametrize("payload", load_payloads(), ids=lambda p: p["label"])
def test_every_device_payload_satisfies_the_contract(payload: dict) -> None:
    parsed = ObservationResultRequest.model_validate(payload)

    assert parsed.label == payload["label"]


@pytest.mark.parametrize("payload", load_payloads(), ids=lambda p: p["label"])
def test_every_device_payload_is_accepted_by_the_endpoint(payload: dict) -> None:
    client, repository = build_client()

    response = client.post(
        f"/v1/analysis/observations/{uuid4()}/results", json=payload
    )

    assert response.status_code == 202, response.text
    assert repository.recorded[0].label == payload["label"]
