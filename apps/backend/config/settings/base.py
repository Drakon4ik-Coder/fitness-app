import os
import tomllib
from datetime import timedelta
from pathlib import Path
from typing import Any

import environ
import sentry_sdk
from django.core.exceptions import ImproperlyConfigured

env = environ.Env()
environ.Env.read_env(os.path.join(Path(__file__).resolve().parents[2], ".env"))

BASE_DIR = Path(__file__).resolve().parents[2]

# Single source of truth for the backend version (docs/RELEASE.md): the
# health endpoint and the OpenAPI info.version both read this, so a release
# bump only ever touches pyproject.toml.
with open(BASE_DIR / "pyproject.toml", "rb") as _pyproject:
    APP_VERSION: str = tomllib.load(_pyproject)["project"]["version"]

# Minimum Android versionCode (the monotonic +<run> build number, not the
# X.Y.Z name) this API still supports, served via /health/ for the in-app
# forced-update gate (KAN-100). Env-only on purpose: ops can lock out builds
# that predate a breaking API change without a code deploy. 0 disables the
# gate — no installed build is ever blocked.
MIN_SUPPORTED_APP_BUILD: int = env.int("MIN_SUPPORTED_APP_BUILD", default=0)

# Current version of the legal documents (KAN-103) — keep it equal to the
# "Last updated" date on /privacy and /terms. Users must have accepted exactly
# this version to use the gated API (accounts.permissions.PolicyConsentAccepted);
# bumping it makes every user re-consent via a blocking screen on next app
# open, so only bump for material policy changes that genuinely need renewed
# consent — not for typo fixes.
POLICY_VERSION = "2026-07-18"

SECRET_KEY = env("DJANGO_SECRET_KEY", default="dev-not-secure")
DEBUG = env.bool("DEBUG", default=True)
ALLOWED_HOSTS = env.list("ALLOWED_HOSTS", default=["*"])

INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    "rest_framework",
    "drf_spectacular",
    "rest_framework_simplejwt",
    # Records every issued refresh token (OutstandingToken) and rejects
    # blacklisted ones on /auth/refresh — this is what lets a password
    # change/reset revoke sessions opened under the old credential.
    "rest_framework_simplejwt.token_blacklist",
    "accounts",
    "preferences",
    "foods",
    "nutrition",
    "nutrients",
]

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    # Must run before anything that reads the client IP (e.g. DRF throttling).
    "config.middleware.CloudflareClientIPMiddleware",
    "whitenoise.middleware.WhiteNoiseMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

ROOT_URLCONF = "config.urls"
TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.debug",
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ]
        },
    }
]

WSGI_APPLICATION = "config.wsgi.application"

DATABASES = {
    "default": env.db(
        "DATABASE_URL", default="postgres://postgres:postgres@localhost:5432/fitness"
    )
}
# Reuse each worker's Postgres connection across requests instead of paying a
# fresh TCP + TLS + auth handshake on every one (KAN-117). Health checks drop a
# connection the server closed while idle, so a DB restart can't 500 the next
# request. Bounded by the gunicorn worker count (one connection each).
DATABASES["default"]["CONN_MAX_AGE"] = env.int("DB_CONN_MAX_AGE", default=60)
DATABASES["default"]["CONN_HEALTH_CHECKS"] = True

# Shared cache (KAN-119). DRF throttles, the meal-times cache bust and the
# FatSecret token must be shared by every gunicorn worker. The default
# LocMemCache is a private dict per process, so limits were enforced
# separately per worker and reset on every deploy. Redis when REDIS_URL is
# set (prod compose); otherwise LocMem, which is fine for single-process dev,
# tests and staging until it gets a Redis instance. Short socket timeouts plus
# ResilientRedisCache mean an outage degrades to cache misses within ~1s
# instead of hanging or 500ing every throttled request.
REDIS_URL = env("REDIS_URL", default="")
if REDIS_URL:
    CACHES = {
        "default": {
            "BACKEND": "config.cache.ResilientRedisCache",
            "LOCATION": REDIS_URL,
            "KEY_PREFIX": "symbio",
            "OPTIONS": {"socket_connect_timeout": 1, "socket_timeout": 1},
        }
    }
else:
    CACHES = {"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}}

AUTH_USER_MODEL = "accounts.User"

# Password validation
# https://docs.djangoproject.com/en/5.2/ref/settings/#auth-password-validators

AUTH_PASSWORD_VALIDATORS = [
    {
        "NAME": "django.contrib.auth.password_validation."
        "UserAttributeSimilarityValidator",
    },
    {
        "NAME": "django.contrib.auth.password_validation.MinimumLengthValidator",
    },
    {
        "NAME": "django.contrib.auth.password_validation.CommonPasswordValidator",
    },
    {
        "NAME": "django.contrib.auth.password_validation.NumericPasswordValidator",
    },
]


# Internationalization
# https://docs.djangoproject.com/en/5.2/topics/i18n/

LANGUAGE_CODE = "en-us"

TIME_ZONE = "UTC"

USE_I18N = True

USE_TZ = True


# Static files (CSS, JavaScript, Images)
# https://docs.djangoproject.com/en/5.2/howto/static-files/

STATIC_URL = "static/"
STATIC_ROOT = BASE_DIR / "staticfiles"
MEDIA_URL = "/media/"
MEDIA_ROOT = BASE_DIR / "media"

# Default primary key field type
# https://docs.djangoproject.com/en/5.2/ref/settings/#default-auto-field

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

REST_FRAMEWORK: dict[str, Any] = {
    "DEFAULT_AUTHENTICATION_CLASSES": (
        "rest_framework_simplejwt.authentication.JWTAuthentication",
    ),
    # Every existing view declares permission_classes explicitly, so this only
    # governs future views that forget to — and those must default to the
    # consent gate (KAN-103), not slip past it. Exempt endpoints (auth flows,
    # /auth/me, accept-policy) opt out by declaring [IsAuthenticated]/[AllowAny].
    "DEFAULT_PERMISSION_CLASSES": (
        "rest_framework.permissions.IsAuthenticated",
        "accounts.permissions.PolicyConsentAccepted",
    ),
    "DEFAULT_SCHEMA_CLASS": "drf_spectacular.openapi.AutoSchema",
    # Baseline throttles applied to every DRF view that doesn't set its own:
    # "anon" keys by client IP, "user" by account id. This is app-level abuse
    # hygiene (a speed bump against a single script), NOT DDoS protection —
    # volumetric defense belongs at the edge (proxy / Cloudflare / WAF).
    # Views with their own throttle_classes (login, register, etc.) override
    # these rather than stacking with them.
    "DEFAULT_THROTTLE_CLASSES": (
        "rest_framework.throttling.AnonRateThrottle",
        "rest_framework.throttling.UserRateThrottle",
    ),
    "DEFAULT_THROTTLE_RATES": {
        "anon": "20/min",
        "user": "100/min",
        # Tighter per-view scopes for sensitive anonymous endpoints.
        "resend_verification": "2/day",  # sends an email per call
        "password_reset": "3/hour",  # sends an email per call
        "login": "5/min",  # credential brute-force / password spray
        "register": "2/min",  # sends a verification email per call
        "google": "10/min",  # outbound token verification to Google per call
        # Keyed by user id (authenticated): the re-auth check verifies the
        # password / Google token, so cap attempts against a stolen access
        # token being used to brute-force the deletion re-auth.
        "account_delete": "5/hour",
        # Same posture as account_delete: the current-password re-auth check
        # must not be brute-forceable with a stolen access token.
        "password_change": "5/hour",
        # Shared by both FatSecret proxy endpoints (search + food detail):
        # every call spends the app-wide partner quota, so the default user
        # rate would let a single account burn 100/min of everyone's budget —
        # the mobile client's politeness limiter is courtesy, not enforcement.
        # The app stays under 9 calls/min per device, so 20/min leaves
        # multi-device headroom; aggregate exhaustion across accounts still
        # surfaces as the handled partner 429.
        "fatsecret": "20/min",
    },
}

# Behind a Cloudflare Tunnel the origin only ever sees the tunnel's address in
# REMOTE_ADDR, so CloudflareClientIPMiddleware rewrites it from the trusted
# CF-Connecting-IP header (see config/middleware.py). When that's on, also pin
# DRF's IP resolution to REMOTE_ADDR (NUM_PROXIES=0) so it uses our corrected
# value instead of the X-Forwarded-For header Cloudflare also appends.
USE_CLOUDFLARE_CLIENT_IP = env.bool("USE_CLOUDFLARE_CLIENT_IP", default=False)
if USE_CLOUDFLARE_CLIENT_IP:
    REST_FRAMEWORK["NUM_PROXIES"] = 0

SIMPLE_JWT = {
    "ACCESS_TOKEN_LIFETIME": timedelta(minutes=5),
    "REFRESH_TOKEN_LIFETIME": timedelta(days=30),
}

SPECTACULAR_SETTINGS = {
    "TITLE": "Fitness API",
    "DESCRIPTION": "Fitness App API",
    "VERSION": APP_VERSION,
    "SERVE_PERMISSIONS": ["rest_framework.permissions.AllowAny"],
    "SERVE_AUTHENTICATION": [],
    # Pinned rather than auto-detected: drf-spectacular derives the prefix with
    # os.path.commonpath, which returns "\api" on Windows and renames every
    # operationId, so `make backend-contract` there drifted from CI's export.
    "SCHEMA_PATH_PREFIX": "/api",
}

SENTRY_DSN = env("SENTRY_DSN", default="").strip() or None
# Staging and prod deploys set SENTRY_ENVIRONMENT ("staging" / "prod") so
# their events are separable in Sentry. The "local" default never reports —
# even with a DSN in a dev .env — because localhost errors are pure noise.
SENTRY_ENVIRONMENT = env("SENTRY_ENVIRONMENT", default="local")

if SENTRY_DSN and SENTRY_ENVIRONMENT != "local":
    sentry_sdk.init(
        dsn=SENTRY_DSN,
        environment=SENTRY_ENVIRONMENT,
        traces_sample_rate=0.1,
    )

GOOGLE_OAUTH_CLIENT_IDS = env.list("GOOGLE_OAUTH_CLIENT_IDS", default=[])

# FatSecret Platform API (KAN-67): a thin backend proxy so the client secret
# never ships to the phone. "premier" is the Premier Free tier scope; override
# per-account if the FatSecret plan changes. Region defaults to blank (omit
# the param → US dataset) because localization is a paid entitlement that no
# free-tier key has — a default that requests GB would break or mis-serve
# every fresh deployment. Set GB explicitly once FatSecret grants it; that
# matches the OFF client's en:united-kingdom normalization so the two food
# sources stay regionally consistent.
FATSECRET_CLIENT_ID = env("FATSECRET_CLIENT_ID", default="").strip()
FATSECRET_CLIENT_SECRET = env("FATSECRET_CLIENT_SECRET", default="").strip()
FATSECRET_SCOPE = env("FATSECRET_SCOPE", default="premier").strip()
FATSECRET_REGION = env("FATSECRET_REGION", default="").strip()
# "oauth1" signs each request (RFC 5849 two-legged HMAC-SHA1) and needs no IP
# whitelisting — FatSecret only enforces its whitelist at the OAuth 2.0 token
# endpoint, which is unusable behind shared egress (Render) without a paid
# dedicated IP. "oauth2" is the token flow, one env flip away if FatSecret
# ever sunsets OAuth 1.0 and our IPs are whitelisted by then.
FATSECRET_AUTH = env("FATSECRET_AUTH", default="oauth1").strip().lower()
if FATSECRET_AUTH not in {"oauth1", "oauth2"}:
    # Fail at startup, not at request time: the client treats everything
    # except "oauth1" as the token flow, so a typo here would silently pick
    # OAuth 2.0 and surface only as inexplicable 502s behind shared egress.
    raise ImproperlyConfigured(
        f"FATSECRET_AUTH must be 'oauth1' or 'oauth2', got {FATSECRET_AUTH!r}."
    )

# Email
# Local/dev defaults to the console backend (emails print to the runserver
# logs). Prod overrides EMAIL_BACKEND to SMTP via env. The same env vars work
# for Gmail (smtp.gmail.com + App Password) or any custom-domain SMTP provider,
# so switching senders later is an env change with no code change.
# EMAIL_BACKEND = env(
#     "EMAIL_BACKEND",
#     default="django.core.mail.backends.console.EmailBackend",
# )
EMAIL_HOST = env("EMAIL_HOST", default="smtp.gmail.com")
EMAIL_PORT = env.int("EMAIL_PORT", default=587)
EMAIL_USE_TLS = env.bool("EMAIL_USE_TLS", default=True)
EMAIL_HOST_USER = env("EMAIL_HOST_USER", default="")
EMAIL_HOST_PASSWORD = env("EMAIL_HOST_PASSWORD", default="")
DEFAULT_FROM_EMAIL = env(
    "DEFAULT_FROM_EMAIL", default=EMAIL_HOST_USER or "noreply@drakon4ik.uk"
)
# Mail is sent synchronously inside the request, so an unresponsive SMTP host
# would otherwise pin one of the few sync gunicorn workers until gunicorn's own
# timeout kills it (KAN-117). Fail fast instead.
EMAIL_TIMEOUT = env.int("EMAIL_TIMEOUT", default=10)

# How long an emailed verification link stays valid.
EMAIL_VERIFICATION_TTL = timedelta(
    hours=env.int("EMAIL_VERIFICATION_TTL_HOURS", default=24)
)

# How long an emailed password-reset link stays valid. Shorter than the
# verification TTL because it grants a credential change.
PASSWORD_RESET_TTL = timedelta(hours=env.int("PASSWORD_RESET_TTL_HOURS", default=1))

# How long an emailed account-deletion link stays valid. Short like the reset
# TTL: it authorizes an irreversible action.
ACCOUNT_DELETION_TTL = timedelta(hours=env.int("ACCOUNT_DELETION_TTL_HOURS", default=1))

# Absolute base URL used to build verification links in emails. When empty we
# fall back to the host of the incoming request (correct in prod behind the
# public domain; fine in dev with the console email backend).
PUBLIC_BASE_URL = env("PUBLIC_BASE_URL", default="").rstrip("/")

# Android Digital Asset Links, served at /.well-known/assetlinks.json. Declaring
# the app here lets Google Password Manager share a saved login between this
# website and the app (so the same credential autofills in both). The
# fingerprints are the SHA-256 of each signing certificate (debug, upload, and
# Play App Signing) — public values, supplied comma-separated. With none set the
# endpoint returns an empty statement list (valid JSON that asserts nothing).
ANDROID_APP_PACKAGE = env("ANDROID_APP_PACKAGE", default="uk.drakon4ik.symbio")
ANDROID_CERT_FINGERPRINTS = env.list("ANDROID_CERT_FINGERPRINTS", default=[])
