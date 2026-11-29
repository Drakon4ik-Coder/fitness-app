"""Shared cache backend (KAN-119).

gunicorn runs several worker processes; Django's default LocMemCache gives
each one a private dict, so DRF throttles, the meal-times cache bust and the
FatSecret token were all per worker. Redis gives every worker one shared
store with atomic counters and native key expiry.
"""

import logging
from collections.abc import Callable
from time import monotonic
from typing import Any, TypeVar

from django.core.cache.backends.base import DEFAULT_TIMEOUT
from django.core.cache.backends.redis import RedisCache
from redis.exceptions import ConnectionError as RedisConnectionError
from redis.exceptions import TimeoutError as RedisTimeoutError

logger = logging.getLogger(__name__)

_UNAVAILABLE = (RedisConnectionError, RedisTimeoutError)

# After a failure, skip Redis entirely for this long. A Redis that hangs
# (accepts connections, never answers) costs the full socket timeout per call,
# and a throttled request makes several calls; without the pause every
# request would stall for seconds and gunicorn's few workers would saturate.
_BREAKER_SECONDS = 5.0

# Bound on deletes remembered for replay, so a long outage can't grow it
# without limit. Past it, those keys just expire on their own TTL.
_MAX_PENDING_DELETES = 1000

T = TypeVar("T")


class ResilientRedisCache(RedisCache):
    """RedisCache that degrades to cache misses while Redis is unreachable.

    Every DRF-throttled request reads and writes the cache, so with the stock
    backend a Redis outage would turn into a 500 on nearly every endpoint.
    Failing open trades rate-limit enforcement for availability during the
    outage, and a warning is logged so the outage is visible. `incr` keeps the
    stock "missing key" ValueError, so counters built on add()/incr() (the
    account-deletion limiter) see an unavailable Redis as a fresh window that
    can't be stored, and deny.

    Deletes are cache invalidations (the meal-times bust), so unlike reads
    they can't simply be dropped: one that fails is remembered and replayed
    before the next call that reaches Redis, or the stale value would be
    served for its whole TTL once Redis answers again.
    """

    def __init__(self, server: str, params: dict[str, Any]) -> None:
        super().__init__(server, params)
        self._skip_until = 0.0
        # Insertion-ordered set of (key, version) still to delete.
        self._pending_deletes: dict[tuple[Any, Any], None] = {}

    def _guarded(
        self, operation: str, call: Callable[[], T], fallback: Callable[[], T]
    ) -> T:
        if monotonic() < self._skip_until:
            return fallback()
        try:
            self._replay_pending_deletes()
            return call()
        except _UNAVAILABLE as exc:
            self._skip_until = monotonic() + _BREAKER_SECONDS
            _warn(operation, exc)
            return fallback()

    def _replay_pending_deletes(self) -> None:
        while self._pending_deletes:
            key, version = next(iter(self._pending_deletes))
            super().delete(key, version)  # Still down: raises, stays queued.
            del self._pending_deletes[(key, version)]

    def get(self, key: Any, default: Any = None, version: Any = None) -> Any:
        return self._guarded(
            "get", lambda: RedisCache.get(self, key, default, version), lambda: default
        )

    def set(
        self, key: Any, value: Any, timeout: Any = DEFAULT_TIMEOUT, version: Any = None
    ) -> None:
        self._guarded(
            "set",
            lambda: RedisCache.set(self, key, value, timeout, version),
            lambda: None,
        )

    def add(
        self, key: Any, value: Any, timeout: Any = DEFAULT_TIMEOUT, version: Any = None
    ) -> bool:
        return self._guarded(
            "add",
            lambda: RedisCache.add(self, key, value, timeout, version),
            lambda: False,
        )

    def delete(self, key: Any, version: Any = None) -> bool:
        def remember() -> bool:
            if len(self._pending_deletes) < _MAX_PENDING_DELETES:
                self._pending_deletes[(key, version)] = None
            return False

        return self._guarded(
            "delete", lambda: RedisCache.delete(self, key, version), remember
        )

    def incr(self, key: Any, delta: int = 1, version: Any = None) -> int:
        def unavailable() -> int:
            raise ValueError("Cache unavailable.")

        return self._guarded(
            "incr", lambda: RedisCache.incr(self, key, delta, version), unavailable
        )


def _warn(operation: str, exc: Exception) -> None:
    logger.warning("Redis cache %s failed, degrading to a miss: %s", operation, exc)
