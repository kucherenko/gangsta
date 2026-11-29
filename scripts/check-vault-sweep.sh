#!/usr/bin/env bash
# Checks hooks/vault-sweep against a throwaway git repository:
# completed -> vault, killed -> boneyard, open and dirty Heists stay,
# references are rewritten, the sweep is idempotent and can be turned off.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SWEEP="$ROOT/hooks/vault-sweep"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILURES=0

fail() { echo "  FAIL: $1"; FAILURES=$((FAILURES + 1)); }

checkpoint() { # <heist> <file> <phase> <status>
  mkdir -p "$REPO/docs/gangsta/$1/checkpoints"
  printf -- '---\nheist: %s\nphase: %s\nstatus: %s\n---\n\nartifacts:\n  - docs/gangsta/%s/specs/contract.md\n' \
    "$1" "$3" "$4" "$1" > "$REPO/docs/gangsta/$1/checkpoints/$2"
}

new_repo() {
  REPO="$WORK/$1"
  mkdir -p "$REPO/docs/gangsta/insights" "$REPO/docs/gangsta/fails"
  git -C "$REPO" init -q
  checkpoint done-heist 2026-01-02-checkpoint-laundering.md laundering completed
  checkpoint done-heist 2026-01-01-checkpoint-the-hit.md the-hit completed
  checkpoint quoted-heist 2026-01-02-checkpoint-laundering.md laundering '"completed"'
  checkpoint killed-heist 2026-01-03-checkpoint-laundering.md laundering killed
  checkpoint open-heist 2026-01-04-checkpoint-the-hit.md the-hit completed
  checkpoint pending-heist 2026-01-05-checkpoint-laundering.md laundering pending-don-approval
  checkpoint dirty-heist 2026-01-06-checkpoint-laundering.md laundering completed
  checkpoint done-heist-2 2026-01-07-checkpoint-laundering.md laundering completed
  checkpoint dirty 2026-01-07-checkpoint-laundering.md laundering completed
  checkpoint yaml-heist 04-laundering.yaml laundering completed
  mkdir -p "$REPO/docs/gangsta/legacy-heist/specs"
  echo "contract" > "$REPO/docs/gangsta/legacy-heist/specs/contract.md"
  printf 'See docs/gangsta/done-heist/specs/contract.md and docs/gangsta/done-heist-2/specs/x.md\n' \
    > "$REPO/docs/gangsta/insights/2026-01-08-note.md"
  git -C "$REPO" add -A
  git -C "$REPO" -c user.email=t@t -c user.name=t commit -qm init
  echo "edit in progress" >> "$REPO/docs/gangsta/dirty-heist/checkpoints/2026-01-06-checkpoint-laundering.md"
}

new_repo main
OUT=$(cd "$REPO" && env -u CLAUDE_PROJECT_DIR -u CURSOR_PROJECT_DIR bash "$SWEEP")
G="$REPO/docs/gangsta"

for h in done-heist quoted-heist done-heist-2 dirty yaml-heist; do
  [ -d "$G/vault/$h/checkpoints" ] && [ ! -e "$G/$h" ] || fail "$h should move to vault/"
done
[ -d "$G/boneyard/killed-heist" ] && [ ! -e "$G/killed-heist" ] || fail "killed-heist should move to boneyard/"
for h in open-heist pending-heist legacy-heist dirty-heist; do
  [ -d "$G/$h" ] || fail "$h should stay in place"
done
echo "$OUT" | grep -qx "skipped dirty-heist: uncommitted changes" || fail "dirty-heist skip not reported"
echo "$OUT" | grep -qx "vault: done-heist" || fail "done-heist move not reported"

grep -q "docs/gangsta/vault/done-heist/specs/contract.md" "$G/insights/2026-01-08-note.md" \
  && grep -q "docs/gangsta/vault/done-heist-2/specs/x.md" "$G/insights/2026-01-08-note.md" \
  || fail "insight references not rewritten"
grep -q "docs/gangsta/vault/done-heist/specs/contract.md" "$G/vault/done-heist/checkpoints/2026-01-02-checkpoint-laundering.md" \
  && grep -q "docs/gangsta/vault/yaml-heist/specs/contract.md" "$G/vault/yaml-heist/checkpoints/04-laundering.yaml" \
  || fail "references inside the moved Heist not rewritten"

STATUS=$(git -C "$REPO" status --porcelain)
echo "$STATUS" | grep -q "^R  docs/gangsta/done-heist/" || fail "move is not a staged rename"
echo "$STATUS" | grep -q "^M  docs/gangsta/insights/2026-01-08-note.md" || fail "rewritten insight is not staged"
[ "$(git -C "$REPO" rev-list --count HEAD)" = 1 ] || fail "sweep must not commit"

AGAIN=$(cd "$REPO" && bash "$SWEEP" | grep -v "^skipped dirty-heist")
[ -z "$AGAIN" ] || fail "second sweep should do nothing, got: $AGAIN"

new_repo optout
OFF=$(cd "$REPO" && GANGSTA_AUTO_VAULT=0 bash "$SWEEP")
[ -z "$OFF" ] && [ -d "$REPO/docs/gangsta/done-heist" ] || fail "GANGSTA_AUTO_VAULT=0 should disable the sweep"

new_repo projectdir
OUT=$(cd "$WORK" && CLAUDE_PROJECT_DIR="$REPO" bash "$SWEEP")
[ -d "$REPO/docs/gangsta/vault/done-heist" ] || fail "CLAUDE_PROJECT_DIR should select the project"

EMPTY="$WORK/empty"; mkdir -p "$EMPTY"
[ -z "$(cd "$EMPTY" && bash "$SWEEP")" ] || fail "project without docs/gangsta should print nothing"

new_repo hook
HOOK_JSON=$(cd "$REPO" && CLAUDE_PLUGIN_ROOT="$ROOT" bash "$ROOT/hooks/session-start")
if command -v node >/dev/null 2>&1; then
  printf '%s' "$HOOK_JSON" | node -e '
    const o = JSON.parse(require("fs").readFileSync(0, "utf8"));
    const c = o.hookSpecificOutput.additionalContext;
    if (!c.includes("<gangsta-vault>") || !c.includes("vault: done-heist")) process.exit(1);
  ' || fail "session-start does not report the sweep in valid JSON"
fi

if [ "$FAILURES" -eq 0 ]; then
  echo "  OK:   vault sweep (vault, boneyard, skips, references, staging, idempotent, opt-out, hook output)"
  exit 0
fi
exit 1
