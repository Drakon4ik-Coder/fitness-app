---
name: delegate-gemini
description: Hand well-scoped work to Antigravity CLI (agy) running Gemini models, so the user's separate Gemini quota is spent before Claude's. Use proactively for self-contained, checkable tasks - writing or fixing tests, boilerplate, mechanical refactors and migrations, small features with a clear spec, codebase questions ("where/how is X done"), summarizing files or logs, second opinions on a design or diff - and whenever the user says delegate, offload, use Gemini, or use agy/Antigravity. Not for tasks that need this conversation's context you can't write down, or ones touching secrets or production.
---

# Delegate to Gemini via agy

The user has two separate pools: Antigravity's Gemini quota and their Claude quota. Spend Gemini first. You stay the lead. You decide what to hand off, write the brief, and **verify everything that comes back** before reporting it as done.

## Run it

```bash
S="$(git rev-parse --show-toplevel)/.claude/skills/delegate-gemini/delegate.sh"
bash "$S" -d <dir> -f brief.md                     # ask mode: answer only, may read files
bash "$S" -M edit -d <repo> -f brief.md            # edit mode: changes land on branch agy/<id>
bash "$S" -M edit -t 1800 -d <repo> -f brief.md    # longer job
```

Write the brief to a file and pass it with `-f`. Text typed into the command line goes through the shell first, so a `$(...)`, backtick or quote copied from a ticket or review would run on this machine.

Use the script from your own checkout, never from a worker's worktree, where a worker could have edited it. Every file a brief needs read must sit inside `-d`: headless agy cancels the whole run on a read outside it.

Run it from the Bash tool (Git Bash on Windows, never PowerShell, which mangles quotes). For anything that may take over 2 minutes, use `run_in_background: true` and continue with other work. You'll be notified when it finishes. You can run several briefs in parallel on independent pieces.

## Pick the model

Use `gemini-4-neon-medium` (the script's default) for all delegated work: features, fixes, tests, refactors, Q&A, summaries. The user chose this; don't step up to a higher effort or a bigger model when a run falls short, sharpen the brief instead.

Exception: a skill that names its own review model, such as `/deliver`'s branch review on `gemini-4-carbon-high`. Carbon is slow: run it with `run_in_background: true` and raise `-t` (e.g. `-t 3600`).

Never use `gemini-4-argon-*` or `gemini-3.8-flash-*` (being retired). If the Gemini quota is exhausted, the script falls back to agy's `claude-sonnet-5-5-medium` on its own (`-n` disables that). That Claude pool is also separate from this session's.

## Write the brief

agy starts cold and sees only the brief and the files. Include:
- the goal and what "done" looks like
- exact files, functions or paths to touch, and anything to leave alone
- how to verify it (the test command, expected behavior)
- constraints: style, libraries, no new dependencies

Never put secrets, tokens or personal data in a brief.

## Handle the result

- **ask mode:** treat the answer as a lead, not a fact. Spot-check claims about the code against the files before relying on them.
- **edit mode:** the script prints the branch, worktree and diff stat. Then:
  1. Read the full diff: `git diff <base> agy/<id>`.
  2. Run the tests yourself, in the worktree or after applying.
  3. Apply it with `git merge --squash agy/<id>`, fix anything off, then clean up the worktree and branch with the command the script printed.
  4. If it's wrong, either send a sharper brief or do it yourself. Don't loop more than twice.
- Any non-zero exit, an empty response, or `DENIED ACTIONS` means the run failed. Read the agy notes in the output.
- Tell the user which parts Gemini did, so they can see where the quota went.

Notes: edit mode lets agy run any shell command, and agy's deny rules were not enforced in testing. The worktree isolates files only; the worker runs as the user. The script therefore starts agy with env-level guards: every git push URL (remote or local path) is rewritten to a dead `blocked://` transport, git credential helpers are cleared with prompting off, and `gh` gets an empty config dir and no token env, so it is logged out. These stop accidents, not a determined process (it could unset them), and network stays open for dependency installs, so still: no secrets in briefs, repo-local work only, and check after a run that nothing outside the worktree changed. Fetches are not blocked: the worker can still read private remotes through the user's SSH keys. Only use edit mode in git repos. Quota can be checked by the user with `/usage` inside interactive `agy`.
