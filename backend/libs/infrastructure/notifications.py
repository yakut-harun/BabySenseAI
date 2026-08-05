from apps.worker.tasks import deliver_notification


class CeleryNotificationAdapter:
    async def send_alert(self, *, alert_id: str, recipient_id: str) -> None:
        # The provider gets an opaque alert ID; the app loads details after authorization.
        deliver_notification.delay(alert_id, recipient_id)
