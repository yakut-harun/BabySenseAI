from celery import Task

from apps.worker.celery_app import celery_app


class RetriableTask(Task):
    autoretry_for = (ConnectionError, TimeoutError)
    retry_backoff = True
    retry_backoff_max = 300
    retry_jitter = True
    max_retries = 5


@celery_app.task(base=RetriableTask, bind=True)
def publish_outbox(self: RetriableTask) -> int:
    """Claim unpublished outbox rows and publish event envelopes.

    DB access belongs in the repository adapter; this task is deliberately
    transport-agnostic so Redis can be replaced with a durable broker.
    """
    return 0


@celery_app.task(base=RetriableTask, bind=True)
def run_analysis_job(self: RetriableTask, job_id: str) -> dict[str, str]:
    return {"jobId": job_id, "status": "completed"}


@celery_app.task(base=RetriableTask, bind=True)
def deliver_notification(self: RetriableTask, alert_id: str, recipient_id: str) -> dict[str, str]:
    # Only the alert ID may be given to push providers.
    return {"alertId": alert_id, "recipientId": recipient_id, "status": "queued"}


@celery_app.task(base=RetriableTask)
def cleanup_orphaned_media() -> int:
    return 0
