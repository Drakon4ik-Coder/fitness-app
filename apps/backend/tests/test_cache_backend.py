import logging
import os
import uuid

import pytest
from django.core.cache.backends.redis import RedisCache
from redis.exceptions import ConnectionError as RedisConnectionError

from config import cache as cache_module
from config.cache import ResilientRedisCache


@pytest.fixture
def unreachable_cache() -> ResilientRedisCache:
    return _unreachable()


class _Clock:
    """Stands in for time.monotonic so the breaker window is controllable."""

    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


@pytest.fixture
def clock(monkeypatch: pytest.MonkeyPatch) -> _Clock:
    fake = _Clock()
    # Only the cache module's clock: the global time.monotonic stays real
    # for everything else running during the test.
    monkeypatch.setattr(cache_module, "monotonic", fake)
    return fake


def _unreachable() -> ResilientRedisCache:
    # Port 1 refuses connections immediately; the short timeouts keep the
    # test fast even where it doesn't.
    return ResilientRedisCache(
        "redis://127.0.0.1:1/0",
        {"OPTIONS": {"socket_connect_timeout": 0.2, "socket_timeout": 0.2}},
    )


@pytest.mark.parametrize(
    ("operation", "expected"),
    [
        ("get", "fallback"),
        ("set", None),
        ("add", False),
        ("delete", False),
    ],
)
def test_unreachable_redis_degrades_to_cache_misses(
    operation: str, expected: object, caplog: pytest.LogCaptureFixture
) -> None:
    # KAN-119: a Redis outage must not 500 every throttled request. A fresh
    # cache per operation: after one failure the breaker skips Redis, which
    # would leave the later operations' own failure paths untested.
    cache = _unreachable()
    calls = {
        "get": lambda: cache.get("k", "fallback"),
        "set": lambda: cache.set("k", 1),
        "add": lambda: cache.add("k", 1),
        "delete": lambda: cache.delete("k"),
    }
    with caplog.at_level(logging.WARNING, logger="config.cache"):
        assert calls[operation]() == expected
    assert f"Redis cache {operation} failed" in caplog.text


def test_unreachable_redis_incr_reads_as_missing_key(
    unreachable_cache: ResilientRedisCache,
) -> None:
    # Counters built on add()/incr() (the account-deletion limiter) see the
    # stock "missing key" ValueError and fail closed.
    with pytest.raises(ValueError):
        unreachable_cache.incr("counter")


def test_after_a_failure_redis_is_skipped_until_the_breaker_resets(
    monkeypatch: pytest.MonkeyPatch, clock: _Clock
) -> None:
    # A hung Redis costs the full socket timeout per call. After one failure
    # the next calls must not touch Redis at all for the breaker window.
    calls: list[str] = []

    def failing_get(
        self: RedisCache, key: str, default: object = None, version: object = None
    ) -> object:
        calls.append(key)
        raise RedisConnectionError("hung")

    monkeypatch.setattr(RedisCache, "get", failing_get)
    cache = ResilientRedisCache("redis://127.0.0.1:1/0", {})

    assert cache.get("a", "miss") == "miss"
    assert cache.get("b", "miss") == "miss"
    assert calls == ["a"]  # "b" never reached Redis

    clock.now += cache_module._BREAKER_SECONDS + 0.1
    assert cache.get("c", "miss") == "miss"
    assert calls == ["a", "c"]  # window over: Redis is tried again


def test_a_failed_delete_is_replayed_once_redis_answers(
    monkeypatch: pytest.MonkeyPatch, clock: _Clock
) -> None:
    # Deletes are invalidations (the meal-times bust). Dropping one would
    # leave the stale value cached for its whole TTL after Redis recovers.
    redis_up = False
    deleted: list[str] = []

    def delete(self: RedisCache, key: str, version: object = None) -> bool:
        if not redis_up:
            raise RedisConnectionError("down")
        deleted.append(key)
        return True

    monkeypatch.setattr(RedisCache, "delete", delete)
    monkeypatch.setattr(
        RedisCache, "get", lambda self, key, default=None, version=None: default
    )
    cache = ResilientRedisCache("redis://127.0.0.1:1/0", {})

    assert cache.delete("meal-times:7") is False
    assert deleted == []

    redis_up = True
    clock.now += cache_module._BREAKER_SECONDS + 0.1
    cache.get("anything")
    assert deleted == ["meal-times:7"]

    cache.get("anything")
    assert deleted == ["meal-times:7"]  # replayed once, not on every call


@pytest.mark.skipif(
    not os.environ.get("REDIS_TEST_URL"),
    reason="needs a real Redis (CI provides one via REDIS_TEST_URL)",
)
def test_workers_share_one_counter_through_redis() -> None:
    # KAN-119's point: two gunicorn workers are two cache instances, and a
    # count one of them records must be visible to the other.
    url = os.environ["REDIS_TEST_URL"]
    worker_a = ResilientRedisCache(url, {"KEY_PREFIX": "kan119-test"})
    worker_b = ResilientRedisCache(url, {"KEY_PREFIX": "kan119-test"})
    key = f"throttle:{uuid.uuid4()}"
    assert worker_a.add(key, 0, timeout=60) is True
    worker_a.incr(key)
    worker_b.incr(key)
    assert worker_a.get(key) == 2
    assert worker_b.get(key) == 2
    worker_a.delete(key)
