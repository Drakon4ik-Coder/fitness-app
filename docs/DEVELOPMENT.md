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

## Coverage (KAN-125)
```
make coverage-backend   # pytest-cov, branch coverage, floor 92%
make coverage-mobile    # flutter test --coverage, floor 83%
```
CI enforces two gates per stack:
- **Overall floor**: `--cov-fail-under` (backend) / `tool/coverage.dart check --min` (mobile). The floors are a ratchet: raise them when coverage grows, never lower them to make a PR pass.
- **Diff coverage on PRs**: `diff-cover` requires 80% of the PR's changed lines to be covered. This is the guard that matters during refactors, where the overall number barely moves.

Mobile runs `dart run tool/coverage.dart helper` first. It generates a gitignored test that imports every `lib/` file, so an untested file counts as 0% instead of disappearing from the report. Backend excludes tests, migrations and the asgi/wsgi/local/prod settings modules (`[tool.coverage.run]` in `pyproject.toml`).

To check diff coverage locally against develop:
```
cd apps/backend && poetry run pytest --cov --cov-report=xml && cd ../..
pipx run diff-cover apps/backend/coverage.xml --compare-branch=origin/develop --fail-under=80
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
