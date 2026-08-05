from uuid import UUID

from libs.modules.ai_analysis.application.ports import InferenceResult


class SafeAbstainingInferenceAdapter:
    """Default adapter until an approved cloud inference provider is configured."""

    async def analyze(self, job_id: UUID, object_key: str) -> InferenceResult:
        return InferenceResult(
            label="uncertain",
            confidence=0.0,
            abstention_reason="provider_not_configured",
            evidence_codes=["analysis_unavailable"],
        )


class DisabledObjectStorageAdapter:
    async def create_scoped_upload_url(
        self,
        *,
        object_key: str,
        checksum: str,
        expires_in_seconds: int,
    ) -> str:
        raise RuntimeError("Cloud media storage is not configured")
