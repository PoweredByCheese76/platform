#!/usr/bin/env bash
# Keeps poweredbycheese.com's product pages in step with each app's site.env,
# the file in every app repository that says where the app shows on the site:
# its hobby (the homepage folder the page lives in, content/<hobby>/) and its
# status (live, beta or building). Format: templates/site.env.
#
# For every homepage product page that names its app (`app: <repository>` in
# the front matter), it reads site.env from that app's default branch. Where
# a page disagrees, it sets the page's status or moves it to its hobby's
# folder, on the homepage branch site-sync, and opens a pull request (or adds
# to the one already open). Homepage CI checks it, and a green run merges it
# and publishes the site.
#
# Runs every 5 minutes from the LaunchAgent com.garyvalley.site-sync, so a
# change to a site.env reaches the site in one CI run, and at the start of the
# weekly pass (queue/weekly.sh). Log: ~/dev/platform/artifacts/site-sync.log.
#
#   queue/site-sync.sh      # needs gh signed in and ~/dev/homepage/repo
set -uo pipefail
org=PoweredByCheese76
dev=$HOME/dev
repo=$dev/homepage/repo
wt=$dev/homepage/worktrees/site-sync
branch=site-sync
lock=$dev/platform/artifacts/site-sync.lock
export PATH=$PATH:/opt/homebrew/bin:/usr/local/bin
export GIT_TERMINAL_PROMPT=0

log() { echo "$(date '+%F %T') $*"; }

# One run at a time (the LaunchAgent and the weekly pass can overlap); a lock
# left by a run that was killed is cleared after 30 minutes.
mkdir -p "$(dirname "$lock")"
if [ -n "$(find "$lock" -maxdepth 0 -mmin +30 2>/dev/null)" ]; then rmdir "$lock"; fi
mkdir "$lock" 2>/dev/null || { log "another run is in progress"; exit 0; }
trap 'rmdir "$lock"' EXIT

# The value of `key:` in a page's front matter.
fm() {
  awk -v k="$2" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
    NR > 1 && index($0, k ": ") == 1 { print substr($0, length(k) + 3); exit }' "$1"
}

# Sets `status:` in a page's front matter, adding it if the page has none.
set_status() {
  awk -v s="$2" 'NR == 1 { print; next }
    !done && /^status:/ { print "status: " s; seen = 1; next }
    !done && $0 == "---" { if (!seen) print "status: " s; done = 1 }
    { print }' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}

open_pr() { gh pr list -R "$org/homepage" --head "$branch" --state open --json number -q '.[0].number // empty'; }

git -C "$repo" fetch --quiet --prune origin || { log "FAILED: cannot fetch homepage"; exit 1; }
pr=$(open_pr) || { log "FAILED: cannot list homepage pull requests"; exit 1; }
# Add to the open pull request (keeping any fix made on it by hand), or start
# again from main.
if [ -n "$pr" ] && git -C "$repo" rev-parse -q --verify "origin/$branch" >/dev/null; then
  base=origin/$branch
else
  base=origin/main
fi
if [ -d "$wt" ]; then
  git -C "$wt" checkout --quiet --force -B "$branch" "$base" && git -C "$wt" clean -fdq
else
  mkdir -p "$(dirname "$wt")" && git -C "$repo" worktree add --quiet --force -B "$branch" "$wt" "$base"
fi || { log "FAILED: cannot set up $wt"; exit 1; }
cd "$wt" || exit 1

failed=0
changes=
for page in content/*/*.md; do
  case $page in content/blog/*) continue ;; esac
  app=$(fm "$page" app)
  [ -n "$app" ] || continue
  # A missing file (or GitHub not answering) leaves the page as it is.
  if ! env=$(gh api "repos/$org/$app/contents/site.env" -H 'Accept: application/vnd.github.raw' 2>/dev/null); then
    log "$app: no site.env on its default branch; $page left as it is"
    continue
  fi
  hobby=$(printf '%s\n' "$env" | sed -n 's/^HOBBY=//p' | tail -1)
  status=$(printf '%s\n' "$env" | sed -n 's/^STATUS=//p' | tail -1)
  case $status in live | beta | building) ;; *)
    log "$app: FAILED, site.env STATUS must be live, beta or building, not '$status'"; failed=1; continue ;;
  esac
  case $hobby in '' | blog | *[!a-z]*) hobby= ;; esac
  if [ -z "$hobby" ] || [ ! -f "content/$hobby.md" ]; then
    log "$app: FAILED, site.env HOBBY must name a hobby page in content/ (coding, cycling, ...)"; failed=1; continue
  fi

  if [ "$(fm "$page" status)" != "$status" ]; then
    set_status "$page" "$status"
    changes="$changes- $app: status $status"$'\n'
  fi
  name=$(basename "$page" .md)
  if [ "$page" != "content/$hobby/$name.md" ]; then
    mkdir -p "content/$hobby"
    if ! git mv "$page" "content/$hobby/$name.md"; then
      log "$app: FAILED, cannot move $page to content/$hobby/"; failed=1; continue
    fi
    changes="$changes- $app: moved to /$hobby/$name. Before this merges, run \`node scripts/make-share-cards.mjs\` on this branch and update PRODUCTS in tests/site.test.mjs."$'\n'
  fi
done

if [ -z "$changes" ]; then
  exit "$failed"
fi

git add -A content
if ! git commit --quiet -m "Sync product listings with the apps' site.env" -m "$changes"; then
  log "FAILED: cannot commit"; exit 1
fi
if [ "$base" = origin/main ]; then
  # A branch left from a closed pull request is replaced.
  git push --quiet --force origin "$branch"
else
  git push --quiet origin "$branch"
fi || { log "FAILED: cannot push $branch"; exit 1; }

body="Each app's \`site.env\` (in its own repository) says which hobby it shows under on the site and its status. These pages disagreed with theirs:

${changes}
Opened by \`queue/site-sync.sh\` in PoweredByCheese76/platform. A green CI run merges it and publishes the site."
if [ -n "$pr" ]; then
  gh pr comment "$pr" -R "$org/homepage" --body "Also:

$changes" >/dev/null
else
  gh pr create -R "$org/homepage" --base main --head "$branch" \
    --title "Sync product listings with the apps' site.env" --body "$body" >/dev/null
fi || { log "FAILED: pushed $branch but cannot open or update its pull request"; exit 1; }
log "synced: $(printf '%s' "$changes" | tr '\n' ' ')"
exit "$failed"
