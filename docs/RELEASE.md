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
touches `apps/backend/**` or `render.yaml` (see `docs/OPERATIONS.md`;
staging forced updates for breaking changes are tracked in KAN-142).

Weekly train steps:

1. Open a `develop → main` PR.
2. Verify Backend CI, Mobile CI, and `contract-compat` are green.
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
dialog linking to the Play listing. The check fails open — an unreachable
backend or malformed payload starts the app normally (offline-first); only
a definitive too-old verdict blocks.

Retiring the old shape in step 4 above will still trip `contract-compat`
against the pre-removal tag, and that red job is a real gate, not just a
warning, until the next release is tagged with the slimmed contract:

- **Staging:** Render's `checksPass` holds back that commit and every later
  one on `develop`. Deploy staging by hand from the Render dashboard
  (Manual Deploy).
- **Production:** Backend CI on `main` is red, so `deploy-server.yml` does
  not deploy automatically. After checking that `contract-compat` is the
  *only* failing job and that step 3 has locked out every build using the
  removed shape, run **Deploy to Production** by hand (Actions →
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
