from celery import Celery

from libs.shared_kernel.config import get_settings

settings = get_settings()
celery_app = Celery(
    "babysense",
    broker=settings.celery_broker_url,
    backend=settings.celery_result_backend,
    include=["apps.worker.tasks"],
)
celery_app.conf.update(
    task_default_queue="babysense",
    task_acks_late=True,
    task_reject_on_worker_lost=True,
    task_routes={"apps.worker.tasks.*": {"queue": "babysense"}},
    task_annotations={"*": {"max_retries": 5, "default_retry_delay": 2}},
    beat_schedule={
        "publish-outbox": {
            "task": "apps.worker.tasks.publish_outbox",
            "schedule": 10.0,
        },
        "cleanup-orphaned-media": {
            "task": "apps.worker.tasks.cleanup_orphaned_media",
            "schedule": 3600.0,
        },
    },
)
