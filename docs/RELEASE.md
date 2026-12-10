# Release Process

## Versioning

The app version is Semantic Versioning (SemVer) `MAJOR.MINOR.PATCH`, stored in
exactly two files that must move together:

- `apps/mobile/pubspec.yaml` — `version: X.Y.Z+1` (the `+1` build number is a
  placeholder; CI overrides it with the workflow run number).
- `apps/backend/pyproject.toml` — `[project] version`. The backend reads this
  at startup (`settings.APP_VERSION`), so the `/health/` payload and the
  OpenAPI `info.version` follow automatically. A bump therefore changes
  `contracts/openapi.yaml` — run `make backend-contract` in the same commit.

## Weekly release train

Production moves on a weekly release train (`develop → main` PR) rather
than a scheduled deploy. A timed deploy can't keep store apps in sync
anyway: store review and user update lag mean the backend can never assume
app and backend move in lockstep, so compatibility (below) is the real
guard. The train adds a reviewable weekly batch, cut together with the
mobile release from the same commit.
Staging (`develop`) deploys automatically once CI passes and the commit
touches `apps/backend/**` or `render.yaml` (see `docs/OPERATIONS.md`). A
breaking contract change on `develop` also force-updates staging installs
automatically (KAN-142, see "Forced update / deprecation window" below).

Weekly train steps:

1. Open a `develop → main` PR.
2. Verify Backend CI, Mobile CI, and `contract-compat` are green. (The one
   exception is a deliberate API retirement: see "Forced update /
   deprecation window" below for when a red `contract-compat` may be
   merged.)
3. Merge. `deploy-server.yml` deploys prod automatically after Backend CI
   passes on `main` and ends with a `/health/?db=1` smoke check.
4. Dispatch **Mobile Release** (`mobile-release.yml`) from `main` on that
   same commit.

Hotfixes use the same PR flow mid-week.

## Cutting a release (manual — Actions → Mobile Release)

Mobile releases are dispatch-only: run the **Mobile Release** workflow on
`main` (it refuses other branches). Verify `main` is green (Backend CI,
Mobile CI) first — dispatch does not wait for CI. The workflow:

1. builds a signed APK and AAB with `versionCode = GitHub run number`
   (monotonic, required by Play),
2. tags the commit `vX.Y.Z+<run number>` (version name from `pubspec.yaml`),
3. publishes a GitHub Release with auto-generated notes and the APK attached;
   the AAB is uploaded as a workflow artifact for the Play Store.

Tester builds don't go through this — use `mobile-staging.yml` (Firebase App
Distribution).

## API compatibility

Because store review and user update lag leave older app builds in the
wild, prod's API must stay compatible with every app build ≥
`MIN_SUPPORTED_APP_BUILD`. Additive changes are safe: new response fields
are fine (clients ignore unknown keys), new request fields must be
optional, and endpoints/fields/enum values still used by supported builds
are never removed or repurposed. Backend CI's `contract-compat` job
checks this with `oasdiff breaking`, but only against the contract at the
latest `v*` release tag, not every release still at or above
`MIN_SUPPORTED_APP_BUILD`. A change that is compatible with the latest
release can still break an older supported build, so before removing
anything, confirm no supported build still uses it (raising the min build
first, as below, is how you get there).

Breaking changes follow **expand → contract** (or use `/api/v2/`):

1. **Expand** — add the new shape alongside the old one and deploy it.
2. **Ship** — release an app build (`N`) that uses the new shape.
3. **Raise min build** — set `MIN_SUPPORTED_APP_BUILD=N` on the backend
   host so older installs hit the forced-update gate.
4. **Contract** — remove the old shape once builds `< N` are locked out.

### Forced update / deprecation window

`/health/` serves `min_supported_build`: the minimum Android `versionCode`
(the monotonic `+<run>` build number, not the `X.Y.Z` name) the backend
still supports. It is read from the `MIN_SUPPORTED_APP_BUILD` environment
variable on the backend host (default 0 = nothing blocked), so ops can
raise it without a code deploy. On startup the app compares its own
`versionCode` against it and, when below, shows a non-dismissible update
dialog linking to the Play listing (staging builds link elsewhere, see
below). The check fails open — an unreachable backend or malformed payload
starts the app normally (offline-first); only a definitive too-old verdict
blocks.

**Staging** raises its own minimum automatically (KAN-142). When a
CI-green push to `develop` changed `contracts/openapi.yaml` since the last
`develop` commit Backend CI cleared (so a change whose own CI went red is
still picked up by the next green push), Backend CI's
`staging-update-trigger` job dispatches **Mobile Staging Distribution**
(`mobile-staging.yml`) in `auto` mode. The run takes the newest `develop`
commit Backend CI has cleared (dispatches can finish out of order) and diffs
its contract against the one at the newest `staging-build-N` tag with
`oasdiff breaking`. Not breaking → nothing is built. Breaking → it builds
and distributes a staging APK whose build number N is that workflow's run
number, raises the staging backend's `MIN_SUPPORTED_APP_BUILD` to N (never
lowers it), redeploys the commit already live on staging so the new value
applies, and only then tags the commit `staging-build-N`, so older staging
installs hit the update dialog. The tag is the next run's baseline, so it
moves only after a successful raise (the redeploy is live): a failed raise
stays retryable, by **Re-run failed jobs** or the next breaking-change
run, instead of being lost. A manual run
with **force update** ticked does the same for breaks oasdiff can't see
(same schema, changed meaning). A manual run without it always distributes;
started from `develop` it also tags, and raises the minimum only if its
contract is breaking against the newest tag (once its tag replaces that
baseline, no later run could see the break). Runs started from any other
branch distribute only: no tag, no raise, and **force update** on one
fails the run instead of being silently ignored. On staging builds the dialog opens the
Firebase App Distribution invite link baked in at build time
(`STAGING_UPDATE_URL`); without a valid link it shows no button and tells
testers to open the Firebase App Tester app or their latest invite email.
Until a first manual run has created a `staging-build-*` tag there is no
baseline, and auto mode builds nothing unless **force update** is ticked
(setup: `docs/OPERATIONS.md`).
Render deploys the breaking backend as soon as CI passes while the APK
takes ~10 min, so in that window old staging installs talk to the new API
unblocked; that is accepted for staging. Prod's `MIN_SUPPORTED_APP_BUILD`
is never raised automatically: step 3 above stays a deliberate, manual
bump.

Retiring the old shape in step 4 above will still trip `contract-compat`
against the pre-removal tag. On pushes to `develop` that job only warns;
on PRs (including the `develop → main` release train) and on `main` it is
a real gate, not just a warning, until the next release is tagged with
the slimmed contract:

- **Staging:** Backend CI stays green, so Render's `checksPass` deploys
  the commit as usual, and the staging forced update above locks out old
  staging installs.
- **Production:** the release-train PR shows `contract-compat` red. Merge
  it only after checking that `contract-compat` is the *only* failing
  check and that step 3 has locked out every build using the removed
  shape; that check replaces train step 2's "all green". After the merge
  Backend CI on `main` is red too, so `deploy-server.yml` does not deploy
  automatically: run **Deploy to Production** by hand (Actions →
  `workflow_dispatch`). That manual run is the explicit sign-off.

## Version bumps (user-facing milestones)

Bump `X.Y.Z` when shipping something worth signalling: a Play Store rollout,
a feature milestone, or an API change clients must care about.

1. Bump both version sources listed above; re-export the contract
   (`make backend-contract`).
2. Move CHANGELOG `Unreleased` items into a new `[X.Y.Z]` section.
3. Land it on `main` through the normal PR flow.
4. Run the **Mobile Release** workflow — the tag becomes `vX.Y.Z+<run>` with
   the new version. Do not create a bare `vX.Y.Z` tag by hand.

## Release notes

Every release publishes with GitHub's auto-generated notes (PR-title list +
compare link). After each release, curate them into the template below: a
brief human-readable summary of `git log <prev tag>..<new tag>`, keeping the
auto-generated "What's Changed" list and compare link at the bottom. Apply
with `gh release edit <tag> --notes-file <file>`. (Asking Claude to "curate
the release notes" does exactly this.)

## Release notes template

```
## Highlights
- ...

## Backend
- ...

## Mobile
- ...

## Infra/Docs
- ...

## Upgrading
- ...
```
