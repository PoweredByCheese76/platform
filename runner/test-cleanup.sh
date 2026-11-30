#!/usr/bin/env bash
# Tests runner/cleanup.sh offline (make test): a fake docker holding what two
# runners' jobs, a compose project and the Mac's own containers left, and
# checks that runner mac-2's cleanup removes its own and nothing else.
set -euo pipefail
cleanup=$(cd "$(dirname "$0")" && pwd)/cleanup.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/ws/homefile/homefile"
printf 'APP := homefile\nPLATFORM ?= x\n' > "$T/ws/homefile/homefile/Makefile"
ws=$(cd "$T/ws/homefile/homefile" && pwd -P)
run=homefile-$(printf '%s' "$ws" | shasum | cut -c1-8)
other=homefile-$(printf '%s' "/elsewhere/_work/homefile/homefile" | shasum | cut -c1-8)

# One line per object: "name label" (label: the runner, or -).
cat > "$T/containers" <<EOF
c-semgrep-mac2 mac-2
c-semgrep-mac mac
$run-smoke -
${run}_web_1 -
$other-smoke -
G-dev-postgres -
EOF
cat > "$T/volumes" <<EOF
v-anon-mac2 mac-2
trivy-mac-2-cache mac-2
${run}_pbdata -
$run-node-cache -
$other-data -
trivy-cache -
G-dev-data -
EOF
cat > "$T/networks" <<EOF
${run}_default -
n-mac2 mac-2
$other-net -
bridge -
EOF

cat > "$T/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
# Lists from $T/<kind>; `rm` removes a line; everything else is logged.
T=$FAKE_DOCKER
echo "docker $*" >> "$T/log"
kind=; case "$1" in ps|rm) kind=containers ;; volume) kind=volumes; shift ;; network) kind=networks; shift ;; esac
case "$1" in
  ps|ls)
    want=; for a in "$@"; do case "$a" in label=io.poweredbycheese.runner=*) want=${a#label=io.poweredbycheese.runner=} ;; esac; done
    while read -r name label; do
      if [ -z "$want" ] || [ "$label" = "$want" ]; then echo "$name"; fi
    done < "$T/$kind" ;;
  rm)
    for a in "$@"; do case "$a" in rm|-*) ;; *)
      grep -q "^$a " "$T/$kind" || { echo "no such object: $a" >&2; exit 1; }
      grep -v "^$a " "$T/$kind" > "$T/tmp"; mv "$T/tmp" "$T/$kind" ;;
    esac; done ;;
esac
DOCKER
chmod +x "$T/bin/docker"
export PATH=$T/bin:$PATH FAKE_DOCKER=$T
fail() { echo "FAIL: $*"; exit 1; }
gone() { grep -q "^$2 " "$T/$1" && fail "$1 $2 was not removed"; true; }
kept() { grep -q "^$2 " "$T/$1" || fail "$1 $2 was removed"; }

echo "1. Without a checkout (job-started): only what is labelled mac-2"
CI_RUNNER=mac-2 bash "$cleanup"
gone containers c-semgrep-mac2; gone volumes v-anon-mac2; gone networks n-mac2
kept containers "$run-smoke"; kept containers c-semgrep-mac; kept volumes trivy-mac-2-cache

echo "2. With the checkout (job-completed): also what is named after its \$(RUN)"
CI_RUNNER=mac-2 bash "$cleanup" "$ws"
gone containers "$run-smoke"; gone containers "${run}_web_1"; gone volumes "${run}_pbdata"; gone networks "${run}_default"
kept volumes "$run-node-cache"

echo "3. Nothing of another runner's job or of the Mac's own"
kept containers c-semgrep-mac; kept containers "$other-smoke"; kept containers G-dev-postgres
kept volumes "$other-data"; kept volumes trivy-cache; kept volumes G-dev-data; kept volumes trivy-mac-2-cache
kept networks "$other-net"; kept networks bridge
grep -q 'network prune -f --filter until=24h' "$T/log" || fail "unused networks not pruned by age"
grep -E 'network prune -f$|container prune|volume prune' "$T/log" && fail "pruned something shared"

echo "4. An app's own Makefile RUN (hp-<hash>) counts too"
mkdir -p "$T/ws/homepage/homepage"
cat > "$T/ws/homepage/homepage/Makefile" <<'MK'
RUN := hp-$(shell printf '%s' "$(CURDIR)" | shasum | cut -c1-8)
MK
hws=$(cd "$T/ws/homepage/homepage" && pwd -P)
hp=hp-$(printf '%s' "$hws" | shasum | cut -c1-8)
printf '%s -\n%s -\nhp-00000000-site -\n' "$hp-site" "$hp-stats" >> "$T/containers"
CI_RUNNER=mac-2 bash "$cleanup" "$hws"
gone containers "$hp-site"; gone containers "$hp-stats"; kept containers hp-00000000-site

echo "5. No runner name: removes nothing by label, never everything"
printf 'c-x -\n' >> "$T/containers"
env -u CI_RUNNER -u RUNNER_NAME bash "$cleanup"
kept containers c-x; kept containers c-semgrep-mac
echo "cleanup: all passed"
