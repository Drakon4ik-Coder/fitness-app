# CLAUDE.md — project conventions

Symbio: a fitness/nutrition tracking app. Monorepo — `apps/backend` (Django
REST Framework + Postgres) and `apps/mobile` (Flutter). Read
`docs/ARCHITECTURE.md` for the map, `docs/CODE_HEALTH.md` for known debt and
refactor guidance.

## Commands

Run from the repo root:

- `make check` — full local CI (both stacks: format check, lint, typecheck, tests, contract drift)
- `make check-backend` / `make check-mobile` — one stack
- `make fmt` / `make lint` / `make test` — narrower slices
- `make backend-contract` — re-export `contracts/openapi.yaml` and fail on drift

Backend deps: `cd apps/backend && poetry install --no-interaction --no-root --sync`.
Mobile deps: `cd apps/mobile && flutter pub get`.

## Hard rules (deliberate decisions — do not "improve" these)

1. **No state-management or routing frameworks.** Plain `StatefulWidget` +
   `setState`; imperative `Navigator`. No Riverpod, no go_router, no get_it,
   no bloc. Do not add such packages to `pubspec.yaml`.
2. **Constructor DI.** Services are nullable constructor params with real
   defaults; tests pass fakes (see `MainShell`, `main_shell_test.dart`).
3. **Layering (mobile).** Pages → `NutritionRepository` → API services +
   local stores. Pages never touch Dio or sqflite directly.
4. **Hand-written JSON models.** No `json_serializable`/`freezed`/codegen.
5. **Timestamps are true UTC instants everywhere.** Grouping into calendar
   days happens in the user's IANA timezone (client and server both). Never
   store local wall-clock times.
6. **API contract discipline.** Any backend endpoint/serializer change must
   re-export `contracts/openapi.yaml` (`make backend-contract`) in the same
   commit — CI fails on drift.
7. **Mirrored nutrient catalog.** `apps/backend/nutrients/catalog.py` and
   `apps/mobile/lib/features/nutrition/data/nutrient_catalog.dart` must change
   together in the same PR. `tests/test_nutrient_catalog_drift.py` (backend)
   fails when they diverge.
8. **Offline sync invariants (KAN-28).** Before touching sync, read
   `nutrition_repository.dart` and `apps/backend/nutrition/views.py` in full.
   Non-negotiables: client-minted UUID is the entry's identity for life;
   outbox replay is idempotent on that UUID; conflicts resolve last-write-wins
   on mutation time; `synced_at` (server-monotonic, cursor basis) is distinct
   from `updated_at` (client-suppliable, LWW basis); deletes are tombstones;
   the sync cursor is bootstrapped *before* day seeding. Each of these guards
   a real race — do not simplify.
9. **Error messages.** Auth endpoints stay deliberately vague (account-
   enumeration defense). `ApiException.isNetworkError` classifies
   offline-vs-server-verdict and the outbox replay depends on it — preserve
   the classification exactly when refactoring error handling.
10. **Theming.** The user picks one of the themes in `AppPalettes.all`
    (default: Sardine Tin; some are light), and it applies whatever the OS
    light/dark setting is. Never assume a dark background. Feature code asks
    for a role, `Theme.of(context).colorScheme` or `AppPalette.of(context)`
    (warning, hairlines, meal and focus accents); no `Color(...)`/`Colors.*`
    literals and no `LuminaHealthColors`, which is only the Neon theme's raw
    values. New themes go in `app_palette.dart`, where
    `app_palette_test.dart` checks their contrast.
11. **OFF (Open Food Facts) is rate-limited.** Enrichment is lazy
    (on-tap) on purpose; never make it eager. Respect
    `off_rate_limiter.dart`.

## Working style

- **Commits:** one-line messages, on feature branches (`features/...`). Do
  not open PRs unless asked (invoking `/deliver` counts as asking).
- **Idea → PR pipeline:** ideas land in Jira KAN as To Do → `/groom KAN-<n>`
  (interactive: Claude restates the goal via `in-your-own-words` and the user
  confirms it, then scope, questions, Subtasks, label `groomed`, Planned
  next) → `/deliver` (Gemini Neon medium writes via `delegate-gemini`, Claude
  Opus gates each diff, then Gemini Carbon high and Opus 5.5 high both review
  the branch, fixes are delegated, and that repeats until it is safe to
  merge; PR into `develop`, In Review, then
  follow-through: Auto-fix on, every review comment (bots included) fixed
  or answered and resolved, conflicts merged away). See
  `.claude/skills/groom` and `.claude/skills/deliver`; run state lives in the
  gitignored `.agent-runs/`.
- **PR descriptions:** three top-level sections, in order: `## TL;DR`,
  `## Problem`, `## Solution`; testing, review findings and merge notes go
  under Solution (`/deliver` fills it from
  `.claude/skills/deliver/pr-body-template.md`). GitHub prefills the three
  sections from `.github/pull_request_template.md`; `gh pr create --body`
  bypasses it, so follow the structure by hand.
- **Docs stay true:** a PR that changes structure, endpoints, or conventions
  updates `docs/ARCHITECTURE.md` (and this file if a rule changes) in the
  same PR.
- **Size discipline:** no new method over ~80 lines; extract private widget
  classes rather than growing `build()`. The two oversized pages
  (`add_food_page.dart`, `nutrition_today_page.dart`) are being shrunk
  incrementally — when you touch a section, extract it (see
  `docs/CODE_HEALTH.md` P1).
- **Comments** explain *why* (invariants, races, product constraints), never
  *what* the next line does. Match the density already in
  `nutrition_repository.dart`.
- **Tests:** backend `pytest` (sqlite in tests), mobile `flutter test` with
  fake services — no network in tests. New extracted widgets get widget
  tests; new endpoints get API tests. Main screens have golden screenshot
  tests (`apps/mobile/test/goldens/`); an intended UI change regenerates
  them via the `update-goldens` PR label (see `docs/DEVELOPMENT.md`).

## Working with the owner

- **Explain as you go.** The owner is learning this codebase: with every
  change, walk through what it does, why it's built that way, the concept
  behind it and the trade-offs, with examples from this code.
- **Quality thresholds follow industry defaults** (coverage: 80% of changed
  lines, 80% overall, 60% per file). Cite the common default when proposing a
  new one.
- **No real users yet** (as of 2026-12): don't add backfills or compatibility
  shims for existing prod data unless asked. Remove this line at launch.

## Machines

The workflow runs on a Windows PC and a Linux server. Everything
shared lives in this repo (`CLAUDE.md`, `.claude/skills/`), so `git pull` is
the sync. Don't keep a personal copy of a repo skill in `~/.claude/skills`: it
overrides the repo's. Logins (`claude`, `agy`, `gh`) and Claude's memory are
per machine, so a rule both need belongs in this file.

## Gotchas

- `NutritionEntry.id == 0` means "created offline, no server id yet" — never
  treat 0 as a real server id.
- Two separate SQLite DBs on device: `food_local_db.dart` (catalog cache,
  schema v8) and `nutrition_local_store.dart` (entries/outbox/day payloads,
  schema v2). Independent migration histories. Since KAN-64 both files are
  namespaced per server user id (`_u<id>` suffix from the JWT's `user_id`
  claim — see `local_db_paths.dart`): logout keeps them (an unsynced outbox
  survives re-login and can never replay into another account), account
  deletion clears them, legacy unsuffixed files are adopted on first scoped
  open. Do not reintroduce a wipe-on-logout.
- Meat foods with cooked-basis labels: grams are stored cooked-equivalent;
  raw entry applies a 0.75 yield factor (see amount sheet logic).
- OFF never provides per-piece nutrition and its search omits serving data —
  that's why piece parsing + lazy enrich exist.

## Worker orchestration (`/deliver`)

Claude (Opus) is the orchestrator, reviewer and decision maker; Gemini,
through the `delegate-gemini` skill's `agy` edit mode, is the implementation
worker. The full procedure is `.claude/skills/deliver/SKILL.md`; the rules
that must not drift:

1. Only groomed tickets get dispatched. The brief is self-contained (agy
   starts cold): the subtask spec, the parent's acceptance criteria,
   invariants, security notes and recorded decisions, written to a file under
   the ignored `.agent-runs/` and never interpolated into a shell command.
2. Each dispatch runs in its own disposable worktree off the feature branch,
   and Claude never edits that worktree while the worker runs. Know what that
   does and doesn't buy: the worktree isolates *files*; it does not isolate
   the worker's process. agy's deny rules aren't enforced, and the worker runs
   as your user, with your network, `gh`/git credentials and environment, so
   AGENTS.md's "no pushes, no Jira, no external systems" is a request, not a
   control. The worker isn't sandboxed on any of our machines, so the
   compensating controls are: `delegate.sh` starts agy with git pushes
   rewritten to a dead transport, git credential helpers cleared and `gh`
   logged out (env-level guards against accidents, which a deliberate process
   could undo); briefs never carry secrets or external URLs; only repo-local
   work is delegated (nothing that needs credentials, production or
   third-party APIs); Verify commands come from an allowlist; and after every
   run Claude checks that nothing outside the worktree changed and no `agy/*`
   branch reached the remote. Process-level isolation (a container) is still
   a known gap.
3. The worker's handoff is a claim, not proof: Claude reads the full diff and
   re-runs the checks itself before squash-merging.
4. At most two review/fix rounds per subtask. The whole-branch review then
   loops until Carbon and Opus have both reviewed the same commit with no real
   critical/high/medium finding open, `make check` is green, and the branch
   meets every acceptance criterion and the ticket's intent; any later
   commit voids that verdict, and after five rounds the ticket is blocked
   rather than waved through. A disagreement Claude can't
   settle from the code is decided by Claude and logged with both positions;
   a new product question blocks the ticket instead of being guessed.
5. Claude owns commits, pushes, pull requests, Jira transitions/comments and
   every other external side effect. Nobody in the pipeline merges the PR,
   pushes to develop/main, or force-pushes. Only two kinds of merge are
   allowed, both into the feature branch: Claude's local squash-merges of
   accepted worker commits, and catch-up merges of `origin/develop`, so the PR
   never goes stale or conflicts. Catch-up merges are never rebases, because
   the branch is already pushed.
6. If the Gemini quota is exhausted, `delegate.sh` falls back to agy's own
   Claude Sonnet pool; if agy is unavailable altogether, Claude implements
   under the same review discipline and says so in the PR.

The worker's required behavior and handoff format live in `AGENTS.md`.
