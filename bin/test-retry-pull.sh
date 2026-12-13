#!/usr/bin/env bash
# bin/retry-pull against a stand-in command: no registry, no waiting.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
dir=$(mktemp -d "${TMPDIR:-/tmp}/test-retry-pull.XXXXXX")
trap 'rm -rf "$dir"' EXIT
export RETRY_PULL_WAIT=0 COUNT="$dir/count"

# Fails with $2 and status $3 for its first $1 runs, then passes.
cat > "$dir/build" <<'S'
#!/usr/bin/env bash
n=$(($(cat "$COUNT") + 1)); echo "$n" > "$COUNT"
[ "$n" -gt "$1" ] && { echo built; exit 0; }
echo "$2" >&2; exit "$3"
S
chmod +x "$dir/build"

# check NAME, expected status, expected runs, then the stand-in's arguments
check() {
  local name=$1 want=$2 runs=$3 status=0; shift 3
  echo 0 > "$COUNT"
  "$here/retry-pull" "$dir/build" "$@" > "$dir/out" 2>&1 || status=$?
  if [ "$status" != "$want" ] || [ "$(cat "$COUNT")" != "$runs" ]; then
    echo "FAIL $name: status $status after $(cat "$COUNT") runs, wanted $want after $runs"; cat "$dir/out"; exit 1
  fi
  echo "ok   $name"
}
check "passes first time" 0 1 0 "" 0
check "a refusal is tried again" 0 3 2 "toomanyrequests: Rate exceeded" 1
check "ECR's wording counts too" 0 2 1 "unexpected status: 429 Too Many Requests" 1
check "five refusals and it gives up" 1 5 9 "toomanyrequests: Rate exceeded" 1
check "a broken build fails at once, with its status" 17 1 9 "npm error: exit code 1" 17
