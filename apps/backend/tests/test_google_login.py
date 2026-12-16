from unittest.mock import patch

import pytest
from django.conf import settings
from django.contrib.auth import get_user_model
from google.auth import exceptions as google_exceptions
from rest_framework.test import APIClient
from rest_framework_simplejwt.token_blacklist.models import BlacklistedToken
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import PolicyAcceptance
from accounts.services import create_user_with_defaults, record_policy_acceptance
from accounts.views import _claim_unverified_account
from preferences.models import UserPreferences

VERIFY = "accounts.views.google_id_token.verify_oauth2_token"
URL = "/api/v1/auth/google"
PASSWORD = "Str0ngPass!word"
POLICY_VERSION = "2026-07-18"


@pytest.fixture(autouse=True)
def _real_policy_version(settings):
    # Test settings run with POLICY_VERSION = "" (gate off), under which a
    # seeded acceptance leaves accepted_policy_version at "" and every
    # consent-reset assertion here would compare "" == "".
    settings.POLICY_VERSION = POLICY_VERSION


def _claims(**overrides):
    data = {
        "aud": "test-client-id",
        "email": "googler@example.com",
        "email_verified": True,
        "name": "Goog Ler",
    }
    data.update(overrides)
    return data


def _password_login(email):
    return APIClient().post(
        "/api/v1/auth/token",
        {"email": email, "password": PASSWORD},
        format="json",
    )


def _is_blacklisted(jti):
    return BlacklistedToken.objects.filter(token__jti=jti).exists()


def _seed_account(email, *, email_verified):
    """A password account with consent and a refresh token on record."""
    user = create_user_with_defaults(
        email=email, password=PASSWORD, email_verified=email_verified
    )
    record_policy_acceptance(user)
    return user, RefreshToken.for_user(user)


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_creates_new_user() -> None:
    with patch(VERIFY, return_value=_claims()):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")

    assert response.status_code == 200
    assert "access" in response.data and "refresh" in response.data
    user = get_user_model().objects.get(email="googler@example.com")
    assert user.email_verified is True
    assert user.has_usable_password() is False  # OAuth-only account
    assert user.display_name == "Goog Ler"  # from Google's name claim
    assert UserPreferences.objects.filter(user=user).exists()


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_claims_unverified_account() -> None:
    # Account pre-hijacking: someone registered this email with their own
    # password and never verified it. Google proves the real inbox owner, who
    # must get the account without the registrant's password, sessions or
    # consent.
    user, seeded = _seed_account("dup@example.com", email_verified=False)
    assert user.accepted_policy_version == POLICY_VERSION

    with patch(VERIFY, return_value=_claims(email="dup@example.com")):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")

    assert response.status_code == 200
    assert get_user_model().objects.filter(email="dup@example.com").count() == 1
    user.refresh_from_db()
    assert user.email_verified is True
    assert user.has_usable_password() is False
    login = _password_login("dup@example.com")
    assert login.status_code == 401
    assert "access" not in login.data and "refresh" not in login.data
    assert _is_blacklisted(seeded["jti"])
    assert not _is_blacklisted(RefreshToken(response.data["refresh"])["jti"])
    assert not PolicyAcceptance.objects.filter(user=user).exists()
    assert user.accepted_policy_version == ""


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_keeps_verified_account_password_and_consent() -> None:
    # Linking Google to an account whose owner already proved the inbox is
    # legitimate and must leave their password, sessions and consent alone.
    user, seeded = _seed_account("owner@example.com", email_verified=True)

    with patch(VERIFY, return_value=_claims(email="owner@example.com")):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")

    assert response.status_code == 200
    login = _password_login("owner@example.com")
    assert login.status_code == 200
    assert "access" in login.data and "refresh" in login.data
    assert not _is_blacklisted(seeded["jti"])
    user.refresh_from_db()
    assert PolicyAcceptance.objects.filter(
        user=user, policy_version=settings.POLICY_VERSION
    ).exists()
    assert user.accepted_policy_version == settings.POLICY_VERSION


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_claim_is_atomic() -> None:
    # A verified row that still has the registrant's password is the hijack
    # itself, so a failure part-way through the claim must roll it all back.
    user, seeded = _seed_account("dup@example.com", email_verified=False)

    with (
        patch(VERIFY, return_value=_claims(email="dup@example.com")),
        patch(
            "accounts.views._revoke_refresh_tokens",
            side_effect=RuntimeError("boom"),
        ),
        pytest.raises(RuntimeError),
    ):
        APIClient().post(URL, {"id_token": "x"}, format="json")

    user.refresh_from_db()
    assert user.email_verified is False
    assert user.check_password(PASSWORD)
    assert PolicyAcceptance.objects.filter(user=user).exists()
    assert user.accepted_policy_version == settings.POLICY_VERSION
    assert not _is_blacklisted(seeded["jti"])


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_rejects_deactivated_account() -> None:
    # A disabled account must not be able to sign in via Google, mirroring the
    # is_active check the password flow gets through authenticate().
    user = create_user_with_defaults(
        email="disabled@example.com",
        password="Str0ngPass!word",
        email_verified=True,
    )
    user.is_active = False
    user.save(update_fields=["is_active"])

    with patch(VERIFY, return_value=_claims(email="disabled@example.com")):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")

    assert response.status_code == 401
    assert "access" not in response.data


@pytest.mark.django_db
@pytest.mark.integration
def test_claim_skips_row_verified_since_the_unlocked_read() -> None:
    # The view decides to claim from an unlocked read; if a password reset
    # verified the row in between, the owner's new password and sessions must
    # survive the stale claim. Covers the in-transaction re-read only: sqlite
    # ignores select_for_update, so the lock itself is not exercised here.
    user, seeded = _seed_account("race@example.com", email_verified=False)
    stale = get_user_model().objects.get(pk=user.pk)
    user.set_password("N3wOwnerPass!word")
    user.email_verified = True
    user.save(update_fields=["password", "email_verified"])

    # True, not falsy: the view reads a falsy result as "account disabled".
    assert _claim_unverified_account(stale) is True

    user.refresh_from_db()
    assert user.check_password("N3wOwnerPass!word")
    assert user.accepted_policy_version == settings.POLICY_VERSION
    assert PolicyAcceptance.objects.filter(user=user).exists()
    assert not _is_blacklisted(seeded["jti"])


@pytest.mark.django_db
@pytest.mark.integration
def test_claim_leaves_row_deactivated_since_the_unlocked_read() -> None:
    # The view's is_active gate also ran on the unlocked read; an account
    # disabled in between must be neither claimed nor signed in.
    user, seeded = _seed_account("gone@example.com", email_verified=False)
    stale = get_user_model().objects.get(pk=user.pk)
    user.is_active = False
    user.save(update_fields=["is_active"])

    assert _claim_unverified_account(stale) is False

    user.refresh_from_db()
    assert user.email_verified is False
    assert user.check_password(PASSWORD)
    assert user.accepted_policy_version == settings.POLICY_VERSION
    assert not _is_blacklisted(seeded["jti"])


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_refuses_when_claim_finds_row_deactivated() -> None:
    _seed_account("gone@example.com", email_verified=False)

    with (
        patch(VERIFY, return_value=_claims(email="gone@example.com")),
        patch("accounts.views._claim_unverified_account", return_value=False),
    ):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")

    assert response.status_code == 401
    assert "access" not in response.data and "refresh" not in response.data


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_claims_unverified_row_promoted_to_staff() -> None:
    # A pre-registered row an operator later promoted in the admin still
    # carries the registrant's password; a staff flag must not exempt it, or
    # the hijack would come with admin rights.
    user, seeded = _seed_account("colleague@example.com", email_verified=False)
    user.is_staff = True
    user.save(update_fields=["is_staff"])

    with patch(VERIFY, return_value=_claims(email="colleague@example.com")):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")

    assert response.status_code == 200
    user.refresh_from_db()
    assert user.email_verified is True
    assert user.has_usable_password() is False
    assert _is_blacklisted(seeded["jti"])
    assert user.accepted_policy_version == ""


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_does_not_claim_deactivated_account() -> None:
    # The is_active gate runs before the claim: a disabled row is neither
    # signed in nor stripped of its password and consent.
    user, seeded = _seed_account("disabled@example.com", email_verified=False)
    user.is_active = False
    user.save(update_fields=["is_active"])

    with patch(VERIFY, return_value=_claims(email="disabled@example.com")):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")

    assert response.status_code == 401
    user.refresh_from_db()
    assert user.email_verified is False
    assert user.check_password(PASSWORD)
    assert user.accepted_policy_version == settings.POLICY_VERSION
    assert not _is_blacklisted(seeded["jti"])


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_rejects_unverified_email() -> None:
    with patch(VERIFY, return_value=_claims(email_verified=False)):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")
    assert response.status_code == 401
    assert get_user_model().objects.count() == 0


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_rejects_wrong_audience() -> None:
    with patch(VERIFY, return_value=_claims(aud="someone-elses-app")):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")
    assert response.status_code == 401


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_rejects_invalid_token() -> None:
    with patch(VERIFY, side_effect=ValueError("bad signature")):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")
    assert response.status_code == 401


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_rejects_untrusted_issuer() -> None:
    # verify_oauth2_token raises GoogleAuthError (not ValueError) when the
    # token is validly signed but minted by a non-Google issuer.
    err = google_exceptions.GoogleAuthError("Wrong issuer.")
    with patch(VERIFY, side_effect=err):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")
    assert response.status_code == 401
    assert get_user_model().objects.count() == 0


@pytest.mark.django_db
@pytest.mark.integration
def test_google_login_handles_transport_error() -> None:
    # A failure reaching Google for signing certs is transient, not a bad
    # token, so it surfaces as 503 rather than a misleading 401.
    err = google_exceptions.TransportError("cert fetch failed")
    with patch(VERIFY, side_effect=err):
        response = APIClient().post(URL, {"id_token": "x"}, format="json")
    assert response.status_code == 503
