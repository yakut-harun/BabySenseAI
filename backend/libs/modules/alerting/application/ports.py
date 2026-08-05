from typing import Protocol


class NotificationPort(Protocol):
    async def send_alert(self, *, alert_id: str, recipient_id: str) -> None: ...
