"""Summarize a finished `mutmut run` for CI (KAN-130).

Writes `mutants/report.md` (score table plus the diff of every surviving
mutant) and prints the table so the workflow can append it to the job
summary. Run from apps/backend after `mutmut run`.
"""

import json
import subprocess
import sys
from pathlib import Path

MUTANTS = Path("mutants")


def mutmut(*args: str) -> str:
    return subprocess.run(
        [sys.executable, "-m", "mutmut", *args],
        check=True,
        capture_output=True,
        text=True,
    ).stdout


def main() -> None:
    try:
        mutmut("export-cicd-stats")
        stats = json.loads((MUTANTS / "mutmut-cicd-stats.json").read_text())
    except (subprocess.CalledProcessError, FileNotFoundError):
        # The report step runs even when `mutmut run` failed (usually the
        # baseline: the unmutated tests don't pass). Say so instead of
        # burying the real failure under this script's traceback.
        print("## Backend mutation score (mutmut)\n")
        print("No score: `mutmut run` did not finish. See the Run mutmut step.")
        return
    # A timeout means the mutant made the tests hang, which a test run
    # notices, so it counts as caught (Stryker's definition). No-test mutants
    # sit in code no selected test reaches; they count against the score like
    # survivors, since nothing would catch them either. Suspicious means the
    # test run ended with an exit code mutmut can't classify: no verdict, so
    # it counts as not caught rather than vanishing from the denominator.
    detected = stats["killed"] + stats["timeout"]
    tested = detected + stats["survived"] + stats["no_tests"] + stats["suspicious"]
    score = 100 * detected / tested if tested else 0.0

    lines = [
        "## Backend mutation score (mutmut)",
        "",
        f"**{score:.1f}%** of mutants detected ({detected}/{tested}: killed"
        " or timed out).",
        "",
        "| killed | survived | no tests | timeout | suspicious | skipped |",
        "|---|---|---|---|---|---|",
        f"| {stats['killed']} | {stats['survived']} | {stats['no_tests']} "
        f"| {stats['timeout']} | {stats['suspicious']} | {stats['skipped']} |",
    ]
    summary = "\n".join(lines)

    survivors = [
        line.split(":")[0].strip()
        for line in mutmut("results").splitlines()
        if line.strip().endswith(("survived", "no tests"))
    ]
    diffs = [mutmut("show", name) for name in survivors]
    body = "\n\n".join(f"```diff\n{diff.strip()}\n```" for diff in diffs)
    (MUTANTS / "report.md").write_text(
        f"{summary}\n\n## Surviving mutants ({len(survivors)})\n\n{body}\n"
    )
    print(summary)


if __name__ == "__main__":
    main()
