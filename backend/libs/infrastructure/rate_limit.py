from time import time

from fastapi import HTTPException, Request
from redis.asyncio import Redis

from libs.shared_kernel.config import get_settings


class RateLimiter:
    def __init__(self, redis: Redis) -> None:
        self.redis = redis
        self.limit = get_settings().rate_limit_per_minute

    async def enforce(self, request: Request, scope: str) -> None:
        now = time()
        bucket = f"rate-limit:{scope}:{int(now // 60)}"
        count = await self.redis.incr(bucket)
        if count == 1:
            await self.redis.expire(bucket, 60)
        if count > self.limit:
            raise HTTPException(
                status_code=429,
                detail="Rate limit exceeded",
                headers={"Retry-After": str(60 - int(now % 60))},
            )
