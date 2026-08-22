"""PostgreSQL adapter for on-device inference results.

The tables live in `database/migrations/*.sql` rather than in SQLAlchemy
models: `monitoring.observations` is range-partitioned on `observed_at` and
carries composite foreign keys, which is why every statement here is written
against the schema directly instead of through the ORM.
"""

import json
from collections.abc import AsyncIterator
from uuid import UUID

from fastapi import Depends
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from libs.modules.ai_analysis.application.ports import OnDeviceResult
from libs.infrastructure.persistence import get_session

_CONFIDENCE_BANDS = ((0.75, "high"), (0.55, "medium"))


def confidence_band(confidence: float) -> str:
    """Mirrors TfliteCryClassifier._confidenceFor in the Flutter app.

    The band is stored rather than derived at read time so that a later change
    to the thresholds cannot silently rewrite what a parent was shown.
    """
    for floor, band in _CONFIDENCE_BANDS:
        if confidence >= floor:
            return band
    return "low"


class SqlOnDeviceResultRepository:
    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    async def record(self, result: OnDeviceResult) -> bool:
        model_version_id = await self._model_version_id(
            result.model_version, result.feature_schema_version
        )

        already_stored = await self._session.scalar(
            text(
                """
                SELECT 1
                FROM ai_platform.predictions
                WHERE observation_id = :observation_id
                  AND model_version_id = :model_version_id
                LIMIT 1
                """
            ),
            {
                "observation_id": str(result.observation_id),
                "model_version_id": str(model_version_id),
            },
        )
        if already_stored:
            return False

        await self._session.execute(
            text(
                """
                INSERT INTO monitoring.observations (
                    id, observed_at, family_id, baby_id, source,
                    observation_type, payload, correlation_id
                )
                VALUES (
                    :observation_id, :observed_at, :family_id, :baby_id, 'mobile',
                    'on_device_inference', '{}'::jsonb, :correlation_id
                )
                ON CONFLICT DO NOTHING
                """
            ),
            {
                "observation_id": str(result.observation_id),
                "observed_at": result.observed_at,
                "family_id": str(result.family_id),
                "baby_id": str(result.baby_id) if result.baby_id else None,
                "correlation_id": result.correlation_id,
            },
        )

        await self._session.execute(
            text(
                """
                INSERT INTO ai_platform.predictions (
                    observation_id, observation_at, model_version_id, label,
                    confidence, confidence_band, abstention_reason,
                    evidence_codes, feature_schema_version, inference_location,
                    inference_latency_ms
                )
                VALUES (
                    :observation_id, :observed_at, :model_version_id, :label,
                    :confidence, :confidence_band, :abstention_reason,
                    CAST(:evidence_codes AS jsonb), :feature_schema_version,
                    'on_device', :inference_latency_ms
                )
                """
            ),
            {
                "observation_id": str(result.observation_id),
                "observed_at": result.observed_at,
                "model_version_id": str(model_version_id),
                "label": result.label,
                "confidence": result.confidence,
                "confidence_band": confidence_band(result.confidence),
                "abstention_reason": result.abstention_reason,
                "evidence_codes": _json_array(result.evidence_codes),
                "feature_schema_version": result.feature_schema_version,
                "inference_latency_ms": result.inference_latency_ms,
            },
        )
        await self._session.commit()
        return True

    async def _model_version_id(self, model_version: str, feature_schema: str) -> UUID:
        """Resolve the shipped model, registering it on first sight.

        A device can only report a model it was given, so refusing an unknown
        version would drop real telemetry from a build that is already in the
        field. It is registered as a `candidate` instead, which keeps it out of
        every query that looks for an approved model.
        """
        existing = await self._session.scalar(
            text(
                """
                SELECT id FROM ai_platform.model_versions
                WHERE model_name = :model_name AND version = :version
                """
            ),
            {"model_name": model_version, "version": model_version},
        )
        if existing:
            return existing

        created = await self._session.scalar(
            text(
                """
                INSERT INTO ai_platform.model_versions (
                    model_name, version, stage, runtime, feature_schema_version,
                    artifact_uri, artifact_checksum
                )
                VALUES (
                    :model_name, :version, 'candidate', 'tflite', :feature_schema,
                    :artifact_uri, repeat('0', 64)
                )
                ON CONFLICT (model_name, version) DO UPDATE
                    SET updated_at = now()
                RETURNING id
                """
            ),
            {
                "model_name": model_version,
                "version": model_version,
                "feature_schema": feature_schema,
                "artifact_uri": f"app-bundle://assets/models/{model_version}.tflite",
            },
        )
        return created


async def get_on_device_result_repository(
    session: AsyncSession = Depends(get_session),
) -> AsyncIterator[SqlOnDeviceResultRepository]:
    yield SqlOnDeviceResultRepository(session)


def _json_array(values: list[str]) -> str:
    return json.dumps(values)
