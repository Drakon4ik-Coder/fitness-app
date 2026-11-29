from types import SimpleNamespace

import pytest
from django.core.cache import cache
from rest_framework.request import Request
from rest_framework.test import APIRequestFactory

from config.throttling import AtomicScopedRateThrottle

_VIEW = SimpleNamespace(throttle_scope="test")


@pytest.fixture(autouse=True)
def _rates(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(AtomicScopedRateThrottle, "THROTTLE_RATES", {"test": "3/min"})
    cache.clear()


def _request(ip: str = "10.0.0.1") -> Request:
    return Request(APIRequestFactory().post("/x", REMOTE_ADDR=ip))


def _throttle(now: float) -> AtomicScopedRateThrottle:
    throttle = AtomicScopedRateThrottle()
    throttle.timer = lambda: now  # type: ignore[method-assign]
    return throttle


def test_counts_every_request_in_the_window() -> None:
    # Each request is a fresh throttle instance, as on separate workers: the
    # count lives only in the shared cache key, bumped atomically.
    allowed = [_throttle(120.0).allow_request(_request(), _VIEW) for _ in range(5)]
    assert allowed == [True, True, True, False, False]


def test_retry_after_is_the_time_left_in_the_window() -> None:
    for _ in range(3):
        _throttle(130.0).allow_request(_request(), _VIEW)
    throttle = _throttle(130.0)
    assert throttle.allow_request(_request(), _VIEW) is False
    assert throttle.wait() == pytest.approx(50.0)  # window is 120..180


def test_a_new_window_starts_a_new_count() -> None:
    for _ in range(3):
        _throttle(170.0).allow_request(_request(), _VIEW)
    assert _throttle(170.0).allow_request(_request(), _VIEW) is False
    assert _throttle(181.0).allow_request(_request(), _VIEW) is True


def test_clients_are_counted_separately() -> None:
    for _ in range(3):
        _throttle(120.0).allow_request(_request("10.0.0.1"), _VIEW)
    assert _throttle(120.0).allow_request(_request("10.0.0.2"), _VIEW) is True


def test_an_unavailable_counter_lets_the_request_through(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # ResilientRedisCache reports an outage as add() -> False and incr() ->
    # ValueError; like the stock throttles, the request is not refused.
    monkeypatch.setattr(cache, "add", lambda *args, **kwargs: False)

    def unavailable(*args: object, **kwargs: object) -> int:
        raise ValueError("Cache unavailable.")

    monkeypatch.setattr(cache, "incr", unavailable)
    assert _throttle(120.0).allow_request(_request(), _VIEW) is True


def test_views_without_a_scope_are_not_throttled() -> None:
    view = SimpleNamespace(throttle_scope=None)
    assert all(_throttle(120.0).allow_request(_request(), view) for _ in range(10))
