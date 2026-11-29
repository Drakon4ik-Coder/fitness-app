"""Rate limits that hold when every gunicorn worker shares one counter.

DRF's SimpleRateThrottle keeps a list of request times in the cache and
updates it with a get followed by a set. With one shared cache (KAN-119) that
read-modify-write is a race: requests handled at the same moment by different
workers read the same list and each write back their own copy, so a burst
spread across workers counts as one request. That defeats the very limits
that matter most, the login and password ones.
"""

from typing import Any

from rest_framework.request import Request
from rest_framework.throttling import ScopedRateThrottle


class AtomicScopedRateThrottle(ScopedRateThrottle):
    """ScopedRateThrottle counted with the cache's atomic add() and incr().

    A fixed window: the count for "this scope, this client, this minute" is
    one cache key that every worker increments in a single step, so parallel
    requests can't overwrite each other. The cost of the simpler window is
    that a client can spend one window's allowance at its very end and the
    next window's at the start of the next, briefly doubling the burst; for
    brute-force protection, where the attacker needs thousands of attempts,
    that's irrelevant.

    While the cache is unreachable incr() raises ValueError, and the request
    is let through: the same fail-open posture as the stock throttles.
    """

    def allow_request(self, request: Request, view: Any) -> bool:
        self.scope = getattr(view, self.scope_attr, None)
        if not self.scope:
            return True
        self.rate = self.get_rate()
        if self.rate is None:
            return True
        limit, duration = self.parse_rate(self.rate)
        if limit is None or duration is None:
            return True
        self.num_requests, self.duration = limit, duration
        self.key = self.get_cache_key(request, view)
        if self.key is None:
            return True

        self.now = self.timer()
        window = int(self.now // duration)
        self._window_ends_at = (window + 1) * duration
        key = f"{self.key}:{window}"
        try:
            # add() is atomic and only succeeds for the window's first request;
            # everyone else increments the counter it created.
            count = 1 if self.cache.add(key, 1, duration) else self.cache.incr(key)
        except ValueError:
            # The key vanished between add and incr (expiry or eviction), or
            # the cache is down. Either way there is no count to enforce.
            return True
        return count <= limit

    def wait(self) -> float | None:
        # Retry-After: the time left until the window resets.
        return max(self._window_ends_at - self.now, 0.0)
