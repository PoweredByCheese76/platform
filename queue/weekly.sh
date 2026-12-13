#!/usr/bin/env bash
# The weekly pass: every app's CI on its default branch, all started at once in
# apps.txt order (the runners take them as they free up), Fridays 11:00: the
# end of the week Renovate's Monday run started, so it covers the week's merged
# updates and security patches. It reruns every check on the latest code with
# the latest advisories and deploys nothing (rescan=true). Runs from the
# LaunchAgent com.garyvalley.ci-weekly; log in ~/dev/platform/artifacts/.
# A full pass starts with queue/site-sync.sh (the homepage's product listings).
#
#   queue/weekly.sh [APP ...]     # default: every app in apps.txt
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd -P)
org=PoweredByCheese76
export PATH=/opt/homebrew/bin:/usr/local/bin:$PATH

all=false
if [ $# -eq 0 ]; then
  all=true
  # shellcheck disable=SC2046 # one app name per line, no spaces
  set -- $(grep -v '^#' "$here/apps.txt")
fi

failed=()
# A full pass first brings the homepage's product listings in step with every
# app's site.env (queue/site-sync.sh; its own log is site-sync.log): a change
# missed during the week opens its homepage pull request now.
if [ "$all" = true ] && ! "$here/queue/site-sync.sh" >> "$HOME/dev/platform/artifacts/site-sync.log" 2>&1; then
  echo "$(date '+%F %T') site-sync: FAILED (see site-sync.log)"; failed+=(site-sync)
fi
# And every app's CLAUDE.md in step with RULES.md (queue/rules-sync.sh).
if [ "$all" = true ] && ! "$here/queue/rules-sync.sh" >> "$HOME/dev/platform/artifacts/rules-sync.log" 2>&1; then
  echo "$(date '+%F %T') rules-sync: FAILED (see rules-sync.log)"; failed+=(rules-sync)
fi
# Start every app's run first, then wait for each: the runners take them as
# they free up, several at once (README, "The runner").
apps=(); ids=()
for app in "$@"; do
  repo=$org/$app
  if ! gh api "repos/$repo/contents/ci.env" --silent 2>/dev/null; then
    echo "$(date '+%F %T') $app: skipped (not on the shared CI yet)"
    continue
  fi
  branch=$(gh repo view "$repo" --json defaultBranchRef -q .defaultBranchRef.name)
  since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  gh workflow run ci.yml -R "$repo" --ref "$branch" -f rescan=true
  # The dispatch returns before the run exists: wait for it to appear.
  id=
  for _ in $(seq 1 30); do
    id=$(gh run list -R "$repo" -w ci.yml -e workflow_dispatch -b "$branch" -L 5 \
      --json databaseId,createdAt -q "[.[] | select(.createdAt >= \"$since\")] | last | .databaseId // empty")
    [ -n "$id" ] && break
    sleep 10
  done
  if [ -z "$id" ]; then
    echo "$(date '+%F %T') $app: FAILED (the run never started)"; failed+=("$app"); continue
  fi
  apps+=("$app"); ids+=("$id")
done
i=0
while [ $i -lt ${#ids[@]} ]; do
  app=${apps[$i]} id=${ids[$i]} repo=$org/${apps[$i]}; i=$((i + 1))
  if gh run watch "$id" -R "$repo" --exit-status --interval 30 >/dev/null 2>&1; then
    echo "$(date '+%F %T') $app: passed  https://github.com/$repo/actions/runs/$id"
  else
    echo "$(date '+%F %T') $app: FAILED  https://github.com/$repo/actions/runs/$id"; failed+=("$app")
  fi
done

if [ ${#failed[@]} -gt 0 ]; then
  osascript -e "display notification \"Failed: ${failed[*]}\" with title \"Weekly CI pass\"" 2>/dev/null
  exit 1
fi
