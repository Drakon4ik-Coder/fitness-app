# Development

## Prereqs
- Python 3.12
- Poetry
- Flutter SDK (stable channel)

## Run Local CI
```
make check
```

## Run Per Module
```
make check-backend
make check-mobile
```

## Other Useful Targets
```
make fmt
make lint
make test
```

## Screenshot (golden) tests (KAN-129)
`apps/mobile/test/goldens/` renders the main screens (today, add food, the
amount and meal sheets, login) at phone size with the real bundled fonts and
compares them against the PNGs in `test/goldens/images/`. They run as part of
`flutter test`.

- **Where they're authoritative:** Linux, which is what CI runs. Up to 0.5% of
  pixels (~6,600 on a phone-size render) may differ, to absorb anti-aliasing
  noise. That reliably catches layout breaks (overflow, clipped or moved
  sections), not every small change: a recolored or nudged icon can slip under
  it, so review the UI diff too. Other platforms render text slightly
  differently (Windows is ~1.3% off), so local runs there allow 5%, which only
  catches large breaks.
- **When one fails in CI:** download the `golden-failures` artifact from the run.
  It holds the expected, actual and diff images.
- **After an intended UI change:** add the `update-goldens` label to the PR. The
  `Update goldens` workflow re-renders them on Linux and uploads a `goldens`
  artifact; copy its PNGs into `apps/mobile/test/goldens/images/` and commit.
  On Linux you can also run
  `cd apps/mobile && flutter test --update-goldens test/goldens`.
- **Upgrading Flutter:** CI pins `flutter-version` in `mobile.yml` and
  `update-goldens.yml` to the release the references were rendered with, since
  a new Flutter can shift text and shadows past the tolerance on every open PR
  at once. Bump both in one PR and re-render with the `update-goldens` label.
- **New screen:** add a `testWidgets` with `matchesGoldenFile('images/<name>.png')`
  to `screens_golden_test.dart`, using fake services and fixed data so the
  render is deterministic.

## Coverage (KAN-125)
```
make coverage-backend   # pytest-cov, branch coverage, floor 80%, 60% per file
make coverage-mobile    # flutter test --coverage, floor 80%, 60% per file
```
CI enforces three gates per stack. The numbers follow common industry practice: SonarQube's default quality gate requires 80% coverage on new code, and Google's guidance calls 75% commendable and 90% exemplary. Never lower a gate to make a PR pass.
- **Diff coverage on PRs (80%)**: `diff-cover` requires 80% of the PR's changed lines to be covered. This is the main gate ("clean as you code"): new and refactored code arrives tested, whatever the overall number does.
- **Overall floor (80%)**: `--cov-fail-under` (backend) / `tool/coverage.dart check --min` (mobile). A backstop; both stacks sit well above it (backend ~98%, mobile ~96%).
- **Per-file floor (60%)**: `scripts/coverage_per_file.py` (backend) / `tool/coverage.dart check --min-file` (mobile). Stops one weak file from hiding behind a high total. Fix a failing file with tests; there is no exemption list.

Mobile runs `dart run tool/coverage.dart helper` first. It generates a gitignored test that imports every `lib/` file, so an untested file counts as 0% instead of disappearing from the report. Backend excludes tests, migrations and the asgi/wsgi/local/prod settings modules (`[tool.coverage.run]` in `pyproject.toml`).

To check diff coverage locally against develop:
```
cd apps/backend && poetry run pytest --cov --cov-report=xml && cd ../..
pipx run diff-cover apps/backend/coverage.xml --compare-branch=origin/develop --fail-under=80
```

## Real-SQLite mobile tests (KAN-127)
`nutrition_local_store_test.dart` and `food_local_db_sqlite_test.dart` run the app's sqflite code against real SQLite through `sqflite_common_ffi` (see `test/real_sqlite.dart`). Its `sqlite3` dependency gets the native library through a Dart build hook: the first `flutter test` after a clean checkout downloads a prebuilt SQLite from the package's GitHub release (checksum-pinned by the package) into `.dart_tool/`, and later runs reuse it. That's a one-time build download like `flutter pub get`; the tests themselves make no network calls. Offline, or behind a proxy that blocks GitHub, point the hook at a local library instead (Linux/macOS only: Windows ships no system SQLite) by adding this to `apps/mobile/pubspec.yaml`:
```yaml
hooks:
  user_defines:
    sqlite3:
      source: system
```

## Mutation testing (KAN-130)
Coverage says a line ran; mutation testing checks a test would notice if it
were wrong. The tools flip operators and constants (`<` to `<=`, `&&` to `||`,
`true` to `false`) one at a time and rerun the relevant tests. A mutant that no
test detects ("survived") is a gap in the assertions.

- **Targets:** backend `nutrition/views.py` and `nutrition/utils.py` (sync,
  LWW, tombstones, day bounds) with mutmut; mobile `nutrition_repository.dart`
  and `meal_suggestion.dart` with `mutation_test`.
- **When it runs:** the `Mutation tests` workflow, on PRs labelled `mutation`,
  weekly, or by hand. It is report-only: the scores go to the job summary,
  and every surviving mutant to the `*-mutation-report` artifacts.
- **Mobile, locally** (from `apps/mobile`, works on Windows; the same run as
  CI):
  ```
  dart pub global activate mutation_test 1.8.0
  dart pub global run mutation_test -b -f all -o mutation-test-report -r mutation/rules.xml mutation/meal_suggestion.xml mutation/nutrition_repository.xml
  ```
  The report lands in `mutation-test-report/`. It edits the target file in
  place while it runs, so don't edit it meanwhile.
- **Backend:** CI only. mutmut needs `fork()`, so it doesn't run on Windows
  (WSL works). Config is `[tool.mutmut]` in `apps/backend/pyproject.toml`.
- **Triage a survivor** by adding a test that fails on it, or, if the mutant
  can't change behavior (an equivalent mutant), note why in the PR.

## Common Fixes
- Backend deps: `cd apps/backend && poetry install --no-interaction --no-root --sync`
- Mobile deps: `cd apps/mobile && flutter pub get`

## Optional Pre-Push Hook
```
./scripts/install-githooks.sh
```
