import pytest
from pydantic import ValidationError

from libs.contracts.api import ObservationResultRequest


def test_on_device_result_rejects_feature_tensor_reference() -> None:
    with pytest.raises(ValidationError):
        ObservationResultRequest(
            model_version="model-1",
            feature_schema_version="v1",
            label="uncertain",
            confidence=0.0,
            evidence_codes=["mfcc_tensor_uploaded"],
        )


def test_on_device_result_accepts_safe_abstention_metadata() -> None:
    result = ObservationResultRequest(
        model_version="model-1",
        feature_schema_version="v1",
        label="uncertain",
        confidence=0.0,
        abstention_reason="insufficient_audio_quality",
        evidence_codes=["insufficient_audio_quality"],
    )

    assert result.label == "uncertain"
