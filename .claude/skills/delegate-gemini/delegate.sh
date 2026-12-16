#!/usr/bin/env bash
# delegate.sh - hand a task to Antigravity CLI (agy), spending the Gemini quota first.
#
# Usage:
#   delegate.sh [-m MODEL] [-M ask|edit] [-d DIR] [-t SECONDS] [-n] [-f PROMPT_FILE | "prompt"]
#   (prompt can also come on stdin)
#
#   -m  model (default gemini-4-neon-medium, used for all delegated work).
#   -M  ask  (default): answer only, may read files, no shell, no edits.
#       edit: may edit files and run any shell command. Runs in a fresh git worktree on
#             branch agy/<id>, commits the result there, and prints the diff stat.
#             Your working tree is never touched.
#   -d  directory to work in (default: current). edit mode requires a git repo.
#   -t  timeout in seconds (default 900)
#   -n  no fallback to agy's Claude models when the Gemini quota is exhausted
set -uo pipefail

MODEL="gemini-4-neon-medium"
FALLBACK="claude-sonnet-5-5-medium"
MODE="ask"; DIR="$PWD"; TIMEOUT=900; NOFALLBACK=0; PROMPT_FILE=""

while getopts "m:M:d:t:nf:h" o; do
  case $o in
    m) MODEL=$OPTARG;; M) MODE=$OPTARG;; d) DIR=$OPTARG;; t) TIMEOUT=$OPTARG;;
    n) NOFALLBACK=1;; f) PROMPT_FILE=$OPTARG;;
    h) sed -n '2,19p' "$0"; exit 0;; *) exit 2;;
  esac
done
shift $((OPTIND-1))

if [[ -n $PROMPT_FILE ]]; then TASK=$(cat "$PROMPT_FILE")
elif [[ $# -gt 0 ]]; then TASK="$*"
elif [[ ! -t 0 ]]; then TASK=$(cat)
else echo "delegate: no prompt given" >&2; exit 2; fi
[[ -z ${TASK// } ]] && { echo "delegate: empty prompt" >&2; exit 2; }

command -v agy >/dev/null || { echo "delegate: agy not found on PATH" >&2; exit 3; }
PY=""
for c in python3 py python; do
  if command -v $c >/dev/null && $c -c "import json" >/dev/null 2>&1; then PY=$c; break; fi
done
[[ -z $PY ]] && { echo "delegate: need python3 (or py) to parse agy output" >&2; exit 3; }
export PYTHONIOENCODING=utf-8

DIR=$(cd "$DIR" && pwd) || exit 2
ID="$(date +%Y%m%d-%H%M%S)-$$"
WORKDIR="$DIR"; BRANCH=""; BASE=""

case $MODE in
  ask)
    AGY_MODE="plan"
    SETTINGS='{}'
    RULES="You are a subworker answering for another agent. You may read files in this directory, but do NOT run shell commands and do NOT edit files. Answer directly and completely in your final message; it is the only thing that gets returned."
    ;;
  edit)
    git -C "$DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
      || { echo "delegate: edit mode needs a git repo (got $DIR)" >&2; exit 2; }
    TOP=$(git -C "$DIR" rev-parse --show-toplevel)
    REL=$(git -C "$DIR" rev-parse --show-prefix)
    BASE=$(git -C "$TOP" rev-parse HEAD) || { echo "delegate: repo has no commits" >&2; exit 2; }
    BRANCH="agy/$ID"
    WT="$(git -C "$TOP" rev-parse --path-format=absolute --git-common-dir)/agy-worktrees/$ID"
    git -C "$TOP" worktree add -q -b "$BRANCH" "$WT" "$BASE" || exit 4
    WORKDIR="$WT/$REL"
    AGY_MODE="accept-edits"
    SETTINGS='{"permissions":{"allow":["command(*)"]}}'
    RULES="You are a subworker for another agent, working in a disposable git worktree. Rules: stay inside this directory; do NOT git commit, push, pull, rebase or change branches; do NOT touch credentials or .env files; no global installs; ask for nothing, decide sensibly yourself. Verify your work (run the relevant tests/build) before finishing. Your final message must summarize: what you changed (files), how you verified it, and anything left undone or uncertain."
    ;;
  *) echo "delegate: -M must be ask or edit" >&2; exit 2;;
esac

FULL_PROMPT="$RULES

TASK:
$TASK"

# Guard rails for the worker's process. agy's own deny rules are not enforced,
# and the worker runs as the user, so without these it could push with the
# user's git credentials or act on GitHub through gh. These are env-level guards
# against accidents, not a sandbox: a worker that deliberately unsets them still
# can. Network stays open on purpose (pub get / poetry install need it).
#  - every push URL is rewritten to blocked:// (no such transport). The empty
#    prefix matches all of them: https, ssh, git://, file:// and local paths,
#    given explicitly or through a remote
#  - git credential helpers are reset and prompting is off, so nothing reaches
#    the user's stored credentials
#  - gh gets an empty config dir and no token env, so it is logged out
GUARD_DIR=$(mktemp -d)
run_agy() { # $1 = model; prints raw output to $OUT
  ( cd "$WORKDIR" || exit 1
    unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
    export GH_CONFIG_DIR="$GUARD_DIR" GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never \
      GIT_CONFIG_COUNT=2 \
      GIT_CONFIG_KEY_0=url.blocked://.pushInsteadOf GIT_CONFIG_VALUE_0= \
      GIT_CONFIG_KEY_1=credential.helper GIT_CONFIG_VALUE_1=
    agy -p "$FULL_PROMPT" --model "$1" --output-format json \
      --mode "$AGY_MODE" --settings "$SETTINGS" --print-timeout "${TIMEOUT}s" ) >"$OUT" 2>&1
}

OUT=$(mktemp)
trap 'rm -f "$OUT"; rm -rf "$GUARD_DIR"' EXIT
USED="$MODEL"
run_agy "$MODEL"

if [[ $NOFALLBACK -eq 0 && $MODEL == gemini* ]] \
   && grep -qiE 'quota|rate.?limit|exhaust|resource_exhausted|429|usage limit' "$OUT" \
   && ! grep -qE '"status"[[:space:]]*:[[:space:]]*"SUCCESS"' "$OUT"; then
  echo "delegate: Gemini quota looks exhausted, retrying on $FALLBACK" >&2
  USED="$FALLBACK"; run_agy "$FALLBACK"
fi

"$PY" - "$OUT" "$USED" "$MODE" <<'EOF'
import json, sys
path, model, mode = sys.argv[1:4]
raw = open(path, encoding="utf-8", errors="replace").read()
j = None
for line in reversed(raw.splitlines()):
    line = line.strip()
    if line.startswith("{") and '"status"' in line:
        try: j = json.loads(line); break
        except Exception: pass
if j is None:
    print(f"== agy FAILED ({model}) ==\n{raw.strip()[-3000:]}"); sys.exit(1)
u = j.get("usage", {})
print(f"== agy {j.get('status')} | {model} | {mode} | {j.get('duration_seconds',0):.0f}s | "
      f"tokens in {u.get('input_tokens')} out {u.get('output_tokens')} (thinking {u.get('thinking_tokens')}) ==")
if j.get("denied_actions"):
    print("DENIED ACTIONS:", ", ".join(d.get("display_name", d.get("action", "?")) for d in j["denied_actions"]))
notes = [l for l in raw.splitlines() if l.strip() and not l.strip().startswith("{")]
if notes: print("agy notes:", " | ".join(notes)[:1000])
print("\n" + ((j.get("response") or "").strip() or "(empty response)"))
ok = j.get("status") == "SUCCESS" and (j.get("response") or "").strip() and not j.get("denied_actions")
sys.exit(0 if ok else 1)
EOF
RC=$?

if [[ $MODE == edit && $RC -ne 0 ]]; then
  # A failed run must not look integrable: leave its partial edits uncommitted.
  echo -e "\n== run failed; nothing committed, worktree kept for inspection =="
  echo "worktree: $WT"
  echo "cleanup: git -C \"$TOP\" worktree remove --force \"$WT\" && git -C \"$TOP\" branch -D $BRANCH"
elif [[ $MODE == edit ]]; then
  # stage agy's changes, but never build/dependency junk (for repos without a .gitignore)
  git -C "$WT" add -A -- . \
    ':(exclude,glob)**/__pycache__/**' ':(exclude,glob)**/*.pyc' \
    ':(exclude,glob)**/node_modules/**' ':(exclude,glob)**/.venv/**' \
    ':(exclude,glob)**/.pytest_cache/**' ':(exclude,glob)**/.DS_Store' >/dev/null 2>&1
  if git -C "$WT" diff --cached --quiet; then
    echo -e "\n== no file changes; removing worktree =="
    git -C "$TOP" worktree remove --force "$WT" && git -C "$TOP" branch -q -D "$BRANCH"
  else
    git -C "$WT" -c user.name="agy subworker" -c user.email="agy@localhost" \
      commit -q --no-verify -m "agy ($USED): ${TASK:0:60}" \
      || { echo "delegate: committing the worker's changes failed; worktree kept: $WT" >&2; exit 4; }
    echo -e "\n== changes committed on branch $BRANCH (base ${BASE:0:8}) =="
    echo "worktree: $WT"
    git -C "$TOP" diff --stat "$BASE" "$BRANCH"
    echo "review:  git -C \"$TOP\" diff $BASE $BRANCH"
    echo "apply:   git -C \"$TOP\" merge --squash $BRANCH"
    echo "cleanup: git -C \"$TOP\" worktree remove --force \"$WT\" && git -C \"$TOP\" branch -D $BRANCH"
  fi
fi
exit $RC
