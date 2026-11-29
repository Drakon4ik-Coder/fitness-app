from typing import NoReturn

import pytest
from django.conf import settings
from django.db import Error, InterfaceError, OperationalError, connection
from django.test import Client, override_settings
from pytest_django import DjangoAssertNumQueries


def test_health() -> None:
    c = Client()
    resp = c.get("/health/")
    assert resp.status_code == 200
    assert resp.json() == {
        "status": "ok",
        "version": settings.APP_VERSION,
        "min_supported_build": settings.MIN_SUPPORTED_APP_BUILD,
    }


@override_settings(MIN_SUPPORTED_APP_BUILD=417)
def test_health_min_supported_build_follows_setting() -> None:
    # The value is env-driven (MIN_SUPPORTED_APP_BUILD) so ops can raise it
    # without a code deploy; that only works if the view reads the setting per
    # request instead of capturing it at import — which is what this asserts.
    resp = Client().get("/health/")
    assert resp.json()["min_supported_build"] == 417


@pytest.mark.django_db
def test_health_shallow_makes_no_queries(
    django_assert_num_queries: DjangoAssertNumQueries,
) -> None:
    with django_assert_num_queries(0):
        resp = Client().get("/health/")
    assert resp.status_code == 200
    assert resp.json()["status"] == "ok"


@pytest.mark.django_db
@pytest.mark.parametrize("db_param", ["true", "0"])
def test_health_non_one_db_param_is_shallow(
    db_param: str,
    django_assert_num_queries: DjangoAssertNumQueries,
) -> None:
    with django_assert_num_queries(0):
        resp = Client().get(f"/health/?db={db_param}")
    assert resp.status_code == 200
    assert resp.json() == {
        "status": "ok",
        "version": settings.APP_VERSION,
        "min_supported_build": settings.MIN_SUPPORTED_APP_BUILD,
    }


@pytest.mark.django_db
def test_health_db_probe_ok() -> None:
    resp = Client().get("/health/?db=1")
    assert resp.status_code == 200
    assert resp.json() == {
        "status": "ok",
        "version": settings.APP_VERSION,
        "min_supported_build": settings.MIN_SUPPORTED_APP_BUILD,
    }


@pytest.mark.django_db
@pytest.mark.parametrize("exc_type", [OperationalError, InterfaceError])
def test_health_db_probe_unavailable(
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
    exc_type: type[Error],
) -> None:
    def _broken_cursor() -> NoReturn:
        raise exc_type("secret-host")

    monkeypatch.setattr(connection, "cursor", _broken_cursor)

    resp = Client().get("/health/?db=1")
    assert resp.status_code == 503
    assert resp.json() == {
        "status": "db_unavailable",
        "version": settings.APP_VERSION,
        "min_supported_build": settings.MIN_SUPPORTED_APP_BUILD,
    }
    assert "secret-host" not in resp.content.decode()
    # The detail the body withholds must still reach Sentry/Render logs.
    failures = [r for r in caplog.records if r.name == "config.urls"]
    assert failures and failures[0].levelname == "ERROR"
    assert failures[0].exc_info is not None
