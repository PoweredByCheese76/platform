#!/usr/bin/env bash
# Copies RULES.md (this repository) into every app's CLAUDE.md, between the
# markers below, so every Claude session in any repository reads the same
# rules, cloud sessions included (they never see ~/dev/CLAUDE.md). Where an
# app's copy differs, it writes the new one on that app's branch rules-sync
# and opens a pull request (or updates the open one); the app's CI checks it
# and automerge takes it. A repository with no CLAUDE.md gets one.
#
# Runs at the start of the weekly pass (queue/weekly.sh); run it by hand after
# changing RULES.md. Only the GitHub API: works from the mini or a cloud
# session with gh signed in.
#
#   queue/rules-sync.sh [app ...]     # default: every app in apps.txt
#   DRY_RUN=1 queue/rules-sync.sh     # say what would change, change nothing
set -uo pipefail
org=PoweredByCheese76
here=$(cd "$(dirname "$0")/.." && pwd)
branch=rules-sync
start='<!-- powered-by-cheese-rules: start (from platform RULES.md, queue/rules-sync.sh; edit there) -->'
end='<!-- powered-by-cheese-rules: end -->'
log() { echo "$(date '+%F %T') rules-sync: $*"; }

if [ $# -gt 0 ]; then apps=("$@"); else
  apps=(); while IFS= read -r a; do apps+=("$a"); done < <(grep -v '^#' "$here/apps.txt" | grep .)
fi
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
failed=0

for app in "${apps[@]}"; do
  [ "$app" = platform ] && continue
  repo=$org/$app
  base=$(gh api "repos/$repo" -q .default_branch) || { log "FAILED: $app: cannot read the repository"; failed=1; continue; }
  gh api "repos/$repo/contents/CLAUDE.md?ref=$base" -H 'Accept: application/vnd.github.raw' > "$tmp/old" 2>/dev/null || : > "$tmp/old"
  # The block replaced where it is, appended at the end if missing, or a new
  # file with the app's name as its title.
  python3 -I - "$tmp/old" "$here/RULES.md" "$tmp/new" "$start" "$end" "$app" <<'PY'
import sys
old_path, rules_path, new_path, start, end, app = sys.argv[1:]
old = open(old_path).read()
block = f"{start}\n{open(rules_path).read().rstrip()}\n{end}\n"
if start in old and end in old:
    head, rest = old.split(start, 1)
    tail = rest.split(end, 1)[1].lstrip("\n")
    new = head + block + (("\n" + tail) if tail else "")
elif old.strip():
    new = old.rstrip("\n") + "\n\n" + block
else:
    new = f"# {app}\n\n" + block
open(new_path, "w").write(new)
PY
  if cmp -s "$tmp/old" "$tmp/new"; then log "$app: up to date"; continue; fi
  if [ -n "${DRY_RUN:-}" ]; then log "$app: would update CLAUDE.md"; continue; fi

  pr=$(gh api "repos/$repo/pulls?head=$org:$branch&state=open" -q '.[0].number // empty')
  if [ -z "$pr" ]; then
    # A fresh branch from the default branch's head (an old one is replaced).
    sha=$(gh api "repos/$repo/git/ref/heads/$base" -q .object.sha) || { failed=1; continue; }
    gh api -X DELETE "repos/$repo/git/refs/heads/$branch" >/dev/null 2>&1 || true
    gh api "repos/$repo/git/refs" -f ref="refs/heads/$branch" -f sha="$sha" >/dev/null || { log "FAILED: $app: cannot create $branch"; failed=1; continue; }
  fi
  cur=$(gh api "repos/$repo/contents/CLAUDE.md?ref=$branch" -q .sha 2>/dev/null || true)
  args=(-X PUT "repos/$repo/contents/CLAUDE.md" -f branch="$branch"
    -f message="Bring the Powered by Cheese rules up to date (platform RULES.md)"
    -f content="$(base64 < "$tmp/new" | tr -d '\n')")
  [ -n "$cur" ] && args+=(-f sha="$cur")
  gh api "${args[@]}" >/dev/null || { log "FAILED: $app: cannot write CLAUDE.md"; failed=1; continue; }
  if [ -z "$pr" ]; then
    pr=$(gh api "repos/$repo/pulls" -f head="$branch" -f base="$base" \
      -f title="Bring the Powered by Cheese rules up to date" \
      -f body="Copies platform's RULES.md into CLAUDE.md (queue/rules-sync.sh). Documentation only; merges itself when green." -q .number) ||
      { log "FAILED: $app: cannot open the pull request"; failed=1; continue; }
  fi
  log "$app: pull request #$pr"
done
exit "$failed"
