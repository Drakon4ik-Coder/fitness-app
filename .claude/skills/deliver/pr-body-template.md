<!--
PR body for /deliver. Keep the three top-level sections exactly (TL;DR,
Problem, Solution) — everything else lives under Solution as ### subsections.
The reader is the repo owner, who is learning the codebase: explain the why
and the concepts, point at exact files, and make every claim checkable.
Delete these comments.
-->
## TL;DR

<2–4 sentences: what the user can now do / what changed, and the single
thing the reviewer most needs to look at.> Jira: [KAN-<n>](<site url from getAccessibleAtlassianResources>/browse/KAN-<n>)

**Safe to merge:** <yes, at `<sha>` after <r> review rounds (Carbon high + <the session's Opus version> high) / not yet: why>

## Problem

<The intent: what the user wants to achieve and the problem behind it (the
ticket's Intent section, or Goal and Original idea on older tickets), why it matters, and the scope agreed in
grooming. List what is explicitly out of scope.>

## Solution

### What changed

| Area | Files | Change | Written by |
|---|---|---|---|
| <backend / mobile / docs> | `path` | <one line> | Gemini `<model>`, <n> review rounds / Claude |

### How it works

<The design walked through end to end — request/data flow, the key
functions with file:line links, and a small diagram if it helps. Explain any
concept the change relies on (e.g. LWW, tombstones, idempotency) in a few
sentences.>

### Decisions and trade-offs

- **<decision>** — <what was chosen, the alternative, why>. <Source:
  grooming (user's answer) / delivery (Claude's call)>

### How to review

1. Suggested reading order: <file → file → file, and why that order>.
2. Look hardest at: <the risky spots — invariants touched, concurrency,
   migrations, auth>.
3. Acceptance criteria → where each is implemented and tested:
   - [ ] AC1 — `file:line`, test `test_name`
4. Manual QA on a phone (when a phone flow is affected; otherwise write
   "none — <why>"): <numbered steps and what you should see>.

### Testing

- `make check` — <pass/fail, with the relevant numbers (tests, coverage)>
- New/changed tests: <list, and what each one proves>
- Not verified locally: <e.g. Postgres-only migration — CI proves it>

### Review and security findings

Every issue found by Claude's per-subtask review, the Carbon and Opus branch
reviews (all rounds) and the security review. Verdict is one of: **Fixed**, **False positive**
(with why), **Accepted risk** (with the rationale and who decided), or
**Open**.

| # | Severity | Source | Where | Issue (what could go wrong) | Verdict | Fix and proof |
|---|---|---|---|---|---|---|
| S1 | high | security-review | `file:line` | <e.g. any logged-in user could read another user's entries by id> | Fixed | `<sha>` + test `test_name` |
| R1 | medium | Claude review | `file:line` | <...> | Fixed | `<sha>` |
| C1 | low | Carbon, round 1 | `file:line` | <...> | False positive — <why> | — |
| S2 | low | Claude security pass | `file:line` | <...> | Accepted risk — <rationale; decided by user in grooming, or by Claude if low> | follow-up <ticket or "none"> |

Open items: <none / list with reason>.

### Follow-ups

- <work deliberately left out, with a suggested ticket>

🤖 Generated with [Claude Code](https://claude.com/claude-code)
