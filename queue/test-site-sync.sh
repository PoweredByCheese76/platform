#!/usr/bin/env bash
# Tests queue/site-sync.sh offline (make test): a scratch HOME holding a small
# homepage whose origin is a local bare repository, and a fake gh that serves
# each app's site.env from $T/envs and records the pull request calls.
set -euo pipefail
sync=$(cd "$(dirname "$0")" && pwd)/site-sync.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; export HOME=$T
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
git init -q --bare -b main "$T/origin.git"
mkdir -p "$T/seed/content/coding" "$T/seed/content/cycling" "$T/seed/content/blog"
printf -- '---\ntitle: Coding\n---\n' > "$T/seed/content/coding.md"
printf -- '---\ntitle: Cycling\n---\n' > "$T/seed/content/cycling.md"
page() { printf -- '---\ntitle: %s\napp: %s\nstatus: %s\norder: 1\n---\n\n# %s\nstatus: body text\n' "$2" "$2" "$3" "$2" > "$T/seed/content/$1/$2.md"; }
for a in homefile cheddar chartbench sat_track; do page coding $a live; done
page coding habit-tracker beta; page cycling CyclingVigilante building
printf -- '---\ntitle: Post\napp: cheddar\n---\n' > "$T/seed/content/blog/post.md"
git -C "$T/seed" init -q -b main && git -C "$T/seed" add -A && git -C "$T/seed" commit -qm seed
git -C "$T/seed" push -q "$T/origin.git" main
mkdir -p "$T/dev/homepage" "$T/dev/platform/artifacts" "$T/bin" "$T/envs"
git clone -q "$T/origin.git" "$T/dev/homepage/repo"
cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "gh $*" >> "$HOME/gh.log"
case "$1 $2" in
  "api repos/"*) app=${2#repos/PoweredByCheese76/}; app=${app%/contents/site.env}; cat "$HOME/envs/$app" 2>/dev/null || exit 1 ;;
  "pr list") cat "$HOME/open-pr" 2>/dev/null; true ;;
  "pr create"|"pr comment") echo 7 > "$HOME/open-pr" ;;
esac
GH
chmod +x "$T/bin/gh"; export PATH=$T/bin:$PATH
for a in homefile cheddar chartbench sat_track; do printf 'HOBBY=coding\nSTATUS=live\n' > "$T/envs/$a"; done
printf '# comment\nHOBBY=coding\nSTATUS=beta\n' > "$T/envs/habit-tracker"
fail() { echo "FAIL: $*"; exit 1; }
show() { git -C "$T/origin.git" show "site-sync:$1" 2>/dev/null; }

echo "1. In step (CyclingVigilante has no site.env): no branch, no PR"
bash "$sync" >/dev/null; git -C "$T/origin.git" rev-parse -q --verify site-sync >/dev/null && fail "pushed with nothing to change"
grep -q "pr create" "$HOME/gh.log" && fail "opened a PR"

echo "2. Status change: branch pushed and PR opened"
printf 'HOBBY=coding\nSTATUS=live\n' > "$T/envs/habit-tracker"
bash "$sync" >/dev/null; grep -qx 'status: live' <<<"$(show content/coding/habit-tracker.md)" || fail "status not set"
grep -q "pr create" "$HOME/gh.log" || fail "no PR"
[ "$(git -C "$T/origin.git" diff --name-only main site-sync)" = content/coding/habit-tracker.md ] || fail "touched more than the page"

echo "3. Unchanged again: nothing new pushed"
before=$(git -C "$T/origin.git" rev-parse site-sync); bash "$sync" >/dev/null
[ "$(git -C "$T/origin.git" rev-parse site-sync)" = "$before" ] || fail "pushed again with nothing to change"

echo "4. Hobby move on the open PR: added on top and commented"
printf 'HOBBY=cycling\nSTATUS=building\n' > "$T/envs/chartbench"
bash "$sync" >/dev/null; grep -qx 'status: building' <<<"$(show content/cycling/chartbench.md)" || fail "not moved/set"
show content/coding/chartbench.md >/dev/null && fail "old page left"
[ "$(git -C "$T/origin.git" rev-parse site-sync~1)" = "$before" ] || fail "did not build on the open PR"
grep -q "pr comment 7" "$HOME/gh.log" || fail "no comment"

echo "5. Bad values: logged failure, exit 1, page untouched"
printf 'HOBBY=knitting\nSTATUS=live\n' > "$T/envs/cheddar"; printf 'HOBBY=coding\nSTATUS=done\n' > "$T/envs/homefile"
if bash "$sync" > "$T/out" 2>&1; then fail "exit 0 on bad values"; fi
grep -q "cheddar: FAILED" "$T/out" || fail "cheddar failure not logged"
grep -q "homefile: FAILED" "$T/out" || fail "homefile failure not logged"
grep -qx 'status: live' <<<"$(show content/coding/cheddar.md)" || fail "a bad site.env changed its page"
grep -q 'status' <<<"$(show content/blog/post.md)" && fail "touched a blog post"
grep -qx 'status: body text' <<<"$(show content/coding/habit-tracker.md)" || fail "lost the body's status line"
echo "site-sync: all passed"
