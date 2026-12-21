# Operations — deploys, backups, monitoring, reboot survival

Production runs on a single self-hosted box at `/home/deployer/symbio`,
deployed by `.github/workflows/deploy-server.yml` (self-hosted runner runs
`docker compose -f docker-compose.prod.yml up -d --build` after Backend CI
passes on a push to `main`, i.e. when the release-train PR merges). Staging
is the Render service (`fitness-backend`) in `render.yaml`. This doc covers
staging and prod deploy operations plus the KAN-46 hardening: nightly
off-host Postgres backups, uptime monitoring, and surviving a host reboot.

## Production deploys

`deploy-server.yml` triggers after a green Backend CI `push` run on `main`
(or via manual `workflow_dispatch`); green *scheduled* weekly CI runs never
deploy. The job sits in `concurrency: { group: prod-deploy,
cancel-in-progress: false }`, so an in-flight deploy is never cancelled —
a cancelled compose rebuild leaves prod half-applied. GitHub keeps at most
one deploy waiting behind it: a newer one replaces an older waiting one
(shown as cancelled in Actions). Every deploy syncs to the tip of `main`,
not to the commit whose CI passed, so a deploy can ship a newer `main`
commit whose Backend CI is still running or red. On a weekly release train
that window is small, but it is real; pinning the checkout to
`workflow_run.head_sha` is tracked in KAN-147.

Each deploy ends with a **Smoke check** step that polls
`http://localhost:8001/health/?db=1` up to 24 times, waiting 5 s after
each failed attempt, and fails the run (red run + GitHub failure email) if
it never returns 200. A failing check takes ~2 min when requests fail fast
(connection refused, 503) and up to ~6 min when every request hits its
10 s cap; the whole job is capped at 30 min. Note that
GitHub reads `workflow_run` and `schedule` workflows from the default branch
(`main`), so workflow trigger changes go live after merging to `main`.

## Staging deploys

Staging (`https://fitness-backend-2ux8.onrender.com`) tracks `develop` on
Render. `.github/workflows/backend.yml` runs on pushes to `develop` (as
well as `main`), and `render.yaml` configures:

- `autoDeployTrigger: checksPass` — Render waits for GitHub checks on
  `develop` to pass before deploying.
- `buildFilter.paths: ["apps/backend/**", "render.yaml"]` — unrelated mobile
  or docs pushes to `develop` do not trigger a Render rebuild.
- `healthCheckPath: /health/` — intentionally shallow so a transient
  Supabase blip does not make Render roll back or restart the service.

Backend CI's `contract-compat` job only warns on pushes to `develop`, so a
breaking contract change still passes checks and deploys to staging; the
next section covers how old staging installs are then forced to update.

### One-time verification (Render dashboard)

Open Render dashboard → `fitness-backend` → **Settings** and confirm:

- **Auto-Deploy** is set to `"After CI Checks Pass"`.
- **Build Filters** include `apps/backend/**` and `render.yaml`.

If the service is not Blueprint-synced, `render.yaml` does not apply
automatically and these settings must be configured by hand.

## Staging forced update (KAN-142)

A CI-green push to `develop` whose `contracts/openapi.yaml` is breaking
against the newest `staging-build-N` tag builds and distributes a new
staging APK (build N = Mobile Staging Distribution's run number), then
raises the Render staging service's `MIN_SUPPORTED_APP_BUILD` to N and
redeploys the commit already live on staging (never the branch tip, which
could be a commit whose CI is still red; if a deploy is in flight the job
waits for it first), waits until Render reports that redeploy live, and
only then tags the commit `staging-build-N`, so
older staging installs get the update dialog. A manual run of **Mobile
Staging Distribution** with **force update** ticked does the same for
breaks oasdiff can't see; it must be started from `develop` (from any
other branch it fails with an error instead of distributing). Runs from
`develop` never overlap and a running one is never cancelled, so a queued
run diffs against the tag the previous one created. GitHub keeps only the
newest *pending* `develop` run, so two quick breaking merges produce one
build (a superseded pending run shows as cancelled; re-dispatch a manual
run if that happened to yours). Runs of other branches queue separately
and can't displace a `develop` run. The detect job's summary shows the
plan (baseline, breaking, build, raise) and the job that raises the
minimum writes its outcome there too.

If a staging run fails (Firebase or Render hiccup), fix the cause and use
**Re-run failed jobs**: it reuses the detect job's plan and the minimum is
never lowered. The jobs run detect → distribute → raise-min-build → tag. A
failed `raise-min-build` reruns with `tag` after it and no rebuild; a
failed `tag` reruns alone; a failed `distribute` job rebuilds and
re-uploads the APK (testers may get a second email). Because the tag comes
last, a failed raise (including a redeploy that never went live) leaves
the previous baseline in place, so the break stays visible to the next
breaking-change run. Nothing retries it before then, and until it succeeds
older staging installs are not blocked, so re-run the failed jobs as soon
as the cause is fixed. **Re-run all jobs** also works but uploads the
APK again (testers get a second email), and a re-run of a run older than
the newest `staging-build-N` tag does nothing. A failed run is not retried
by the next push unless that push changes the contract again, so don't
leave one red. The flow, and why prod is left alone, is in `docs/RELEASE.md`
→ "Forced update / deprecation window".

### One-time setup

1. Firebase console → **App Distribution** → **Invite links** → create a
   link for the "testers" group; save it as the repo Actions variable
   `STAGING_UPDATE_URL`. Staging builds bake it in and the update dialog
   opens it; without it the dialog only tells testers to open the Firebase
   App Tester app or their latest invite email.
2. GitHub → **Settings → Environments** → new environment
   `staging-render`, deployment branches limited to `develop`. Add the
   secret `RENDER_API_KEY` (Render → **Account settings → API keys**) and
   the variable `RENDER_STAGING_SERVICE_ID` (the `srv-…` id in the staging
   service's dashboard URL). Only the job that raises the minimum uses this
   environment, so manual runs that should raise it must be started from
   `develop`. (A build of any other branch still reaches testers, but is
   never tagged and never raises the minimum; ticking **force update** on
   one fails the run.)
3. Seed the baseline: run **Mobile Staging Distribution** by hand from
   `develop` once after the KAN-142 merge. Its `staging-build-N` tag is
   what auto mode diffs against; until it exists, breaking changes build
   nothing ("no staging baseline yet"). The one exception is a run with
   **force update** ticked, which always builds and raises.
4. Rotate the Render key if it is ever exposed: Render API keys are
   account-wide, so it can manage every service in the Render account, not
   just staging.
5. Local caveat: a local
   `flutter run --flavor staging --dart-define=APP_ENV=staging` build has
   build number 1 and is blocked once staging's minimum is above 1; pass
   `--build-number=` with a large number when testing against staging.

## Staging keep-alive

Supabase free tier pauses after ~7 idle days (an idle pause took staging
down on 2026-11-29). `.github/workflows/staging-keepalive.yml` runs on
cron `17 6 */3 * *` (every 3 days) plus `workflow_dispatch` with no secrets:
it curls `https://fitness-backend-2ux8.onrender.com/health/?db=1` with
cold-start retries and fails if it never gets HTTP 200. A red keep-alive
run means the deep probe failed, not necessarily that the database is
paused: check the Render service (deploy state, logs), then Supabase, then
whether the GitHub runner could reach Render at all, before restoring or
redeploying.

To restore a paused database: open **Supabase dashboard → project →
Restore**, then trigger a manual redeploy on Render so `fitness-backend`
reconnects cleanly.

GitHub only runs a workflow's `schedule`, and only lists it for manual
`workflow_dispatch`, once the file is on the default branch (`main`), so
until the release train carries `staging-keepalive.yml` to `main` there is
no keep-alive: ping staging by hand with
`curl -fsS https://fitness-backend-2ux8.onrender.com/health/?db=1` if it
has been idle for a few days. GitHub also disables scheduled workflows after
60 days without repository activity; if staging pauses again, check
`gh workflow list --all` for `disabled_inactivity` and re-enable it.

## Database backups

`ops/db-backup/` is a sidecar container in `docker-compose.prod.yml`. Every
night at 03:00 UTC (`BACKUP_HOUR_UTC` to change) it:

1. `pg_dump --format=custom` of the prod database over the compose network,
2. verifies the dump with `pg_restore --list` (a dump that can't be read is
   worse than an alert),
3. ships it off-host with `rclone copyto` to `BACKUP_RCLONE_REMOTE`,
4. prunes remote copies older than `BACKUP_RETENTION_DAYS` (default 30),
5. pings `BACKUP_HEALTHCHECK_URL` on success, `<url>/fail` on any failure.

There is deliberately no on-host copy: the threat model is losing the box
(or its docker volume), and the DB is small enough that restore-from-remote
is fast.

### One-time setup (prod host)

All config lives in `/home/deployer/symbio/.env` (gitignored, survives the
deploy workflow's `git clean -fd`). rclone is configured purely through
`RCLONE_CONFIG_<NAME>_*` env vars — no rclone.conf to mount. The chosen
destination is **Cloudflare R2** (10 GB free, zero egress, same account as
DNS): enable R2 in the Cloudflare dashboard, create a private bucket
`symbio-db-backups`, and create an R2 API token scoped to **that bucket
only** with Object Read & Write — the prod host holds this key, so limit
the blast radius.

```bash
# .env additions
BACKUP_RCLONE_REMOTE=offsite:symbio-db-backups
BACKUP_HEALTHCHECK_URL=https://hc-ping.com/<uuid>   # from healthchecks.io
# BACKUP_RETENTION_DAYS=30                          # default
# BACKUP_HOUR_UTC=3                                 # default

RCLONE_CONFIG_OFFSITE_TYPE=s3
RCLONE_CONFIG_OFFSITE_PROVIDER=Cloudflare
RCLONE_CONFIG_OFFSITE_ACCESS_KEY_ID=...             # from the R2 API token
RCLONE_CONFIG_OFFSITE_SECRET_ACCESS_KEY=...
RCLONE_CONFIG_OFFSITE_ENDPOINT=https://<account-id>.r2.cloudflarestorage.com
# Required with a bucket-scoped token: rclone otherwise tries to check/create
# the bucket before uploading, and CreateBucket is denied → 403 AccessDenied
# ("failed to prepare upload") on every copy.
RCLONE_CONFIG_OFFSITE_NO_CHECK_BUCKET=true
```

(Any S3-compatible provider works the same way — swap `PROVIDER`/`ENDPOINT`;
Backblaze B2 alternatively supports the native `TYPE=b2` backend with
`ACCOUNT`/`KEY` vars.)

The remote name in `BACKUP_RCLONE_REMOTE` (before the `:`) must match the
`<NAME>` in the `RCLONE_CONFIG_<NAME>_*` vars, uppercased.

Then create the dead-man check on [healthchecks.io](https://healthchecks.io):
schedule "daily", grace time 6 hours, alert to email. This is what catches
"the backup silently stopped running" — the /fail ping catches "the backup
ran and broke".

### Verify a run without waiting for 03:00

```bash
cd /home/deployer/symbio
docker compose -f docker-compose.prod.yml up -d --build db-backup
docker compose -f docker-compose.prod.yml exec db-backup backup.sh
rclone lsl "$BACKUP_RCLONE_REMOTE"   # or check the bucket in the provider UI
```

### Restore drill (also the actual restore procedure)

Do this once after setup, and after any Postgres major-version bump:

```bash
cd /home/deployer/symbio
# pull the latest dump using the same env the sidecar uses
docker compose -f docker-compose.prod.yml exec db-backup sh -c \
  'rclone copy "$BACKUP_RCLONE_REMOTE/<file>.pgdump" /tmp/'
# restore into a scratch database and sanity-check row counts
docker compose -f docker-compose.prod.yml exec db psql -U postgres \
  -c 'CREATE DATABASE restore_check;'
docker compose -f docker-compose.prod.yml exec db-backup sh -c \
  'PGPASSWORD="$POSTGRES_PASSWORD" pg_restore --host=db --username=postgres \
     --dbname=restore_check /tmp/<file>.pgdump'
docker compose -f docker-compose.prod.yml exec db psql -U postgres -d restore_check \
  -c 'SELECT count(*) FROM nutrition_mealentry;'
docker compose -f docker-compose.prod.yml exec db psql -U postgres \
  -c 'DROP DATABASE restore_check;'
```

For a real disaster (volume lost): bring up `db` empty, restore into the
real database name with `--clean --if-exists`, then start `backend`.

Version-drift note: the sidecar's `pg_dump` major version must match the
`postgres` image in `docker-compose.prod.yml`. When bumping one, bump the
other (`ops/db-backup/Dockerfile`) — a mismatch fails the nightly run loudly
rather than producing dumps.

## Shared cache (Redis)

`docker-compose.prod.yml` runs a `redis:7-alpine` sidecar, and the backend
gets `REDIS_URL=redis://redis:6379/0` (KAN-119). It's a pure cache: no
persistence, a 64 MB cap with LRU eviction, and nothing in it needs backing
up. It holds DRF rate-limit counters, the learned meal-times cache and the
FatSecret OAuth token. Without it, each gunicorn worker kept its own copy:
rate limits were effectively ×3 and reset on every deploy.

If Redis goes down, the backend keeps serving (`config.cache.ResilientRedisCache`
treats it as cache misses and logs `Redis cache … failed` warnings). After a
failure each worker stops calling Redis for 5 seconds, so a hung Redis costs
one timeout per worker per 5s instead of one per cache call. Cache deletes
that fail (the meal-times invalidation) are replayed as soon as Redis answers
again, and each worker keeps its own copy of the FatSecret token for the
outage. While Redis is down:

- rate limits aren't enforced, including the in-app account deletion
  (`DELETE /api/v1/auth/me`), whose re-auth attempt limit fails open like
  every other throttle;
- the logged-out web deletion form (`/delete-account`) refuses requests: its
  own counter fails closed, so it can't be used to send unlimited emails.

The backend also starts without Redis (compose only waits for the Redis
container to start, not to be healthy), so a deploy during an outage serves
degraded rather than not at all. Restart with
`docker compose -f docker-compose.prod.yml restart redis`.

The per-endpoint limits (login, register, password reset, FatSecret, …) use
`config.throttling.AtomicScopedRateThrottle`: one counter per client per
window, bumped with Redis's atomic increment, so requests landing on
different workers at the same moment can't overwrite each other's count.

Staging (Render) has no Redis and falls back to the per-process cache. Add a
Render Key Value instance and set `REDIS_URL` there to match prod.

## Uptime monitoring

`/health/` (`config/urls.py`) is a shallow liveness endpoint by default (it
never touches the DB) — it proves DNS → TLS → reverse proxy → gunicorn and
is what Render's health check and the mobile forced-update check call
(db-down surfaces as 500s on real endpoints and in Sentry). Pass `?db=1`
(`GET /health/?db=1`) for a deep DB probe that runs `SELECT 1`: it returns
200 (`status: "ok"`) when the DB is up and 503 (`status: "db_unavailable"`,
with no error detail in the body) when it is down. The prod post-deploy
smoke check and `staging-keepalive.yml` use `?db=1`.

Setup (manual, free tier): [UptimeRobot](https://uptimerobot.com) HTTP(s)
monitor on `https://symbio.drakon4ik.uk/health/`, 5-minute interval,
keyword check for `"status": "ok"`, alert to email. Optionally a second
monitor for staging (`https://fitness-backend-2ux8.onrender.com/health/`)
with alerts off — Render free tier sleeps, so it would only be noise.

## Host reboot survival

`docker-compose.prod.yml` sets `restart: unless-stopped` on every service,
which restarts containers after a reboot **only if** the docker daemon
itself starts. Verify on the host:

```bash
systemctl is-enabled docker            # must be "enabled"
systemctl is-enabled <runner-service>  # actions-runner service, or deploys
                                       # silently stop after a reboot
```

The GitHub Actions runner is the easy one to forget: containers come back
without it, but the next push to `main` never deploys. If it was installed
with `./svc.sh install`, it is a systemd unit named
`actions.runner.<org-repo>.<name>.service`.

After the next planned reboot, confirm: `docker ps` shows `db`, `backend`,
`db-backup`; the UptimeRobot monitor stayed green (or alerted and
recovered); the healthchecks.io check pings the following night.
