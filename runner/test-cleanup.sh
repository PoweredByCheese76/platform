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
preview-homefile-17-nuxt - preview-homefile-17-nuxt:abc
cv-run - ghcr.io/poweredbycheese76/cyclingvigilante/app:inuse
EOF
# Images: "name:tag last-tagged".
now=$(date -u +%Y-%m-%dT%H:%M:%SZ); old=2020-01-01T00:00:00.123456789Z
cat > "$T/images" <<EOF
$run-site:abc $now
$other-site:abc $now
hp-0badcafe-site:abc $old
ghcr.io/garyvalley/homefile/nuxt:x $old
ghcr.io/poweredbycheese76/cyclingvigilante/app:inuse $old
ghcr.io/poweredbycheese76/chartbench/app:new $now
G-dev-thing:latest $old
preview-homefile-17-nuxt:abc $old
postgres:16 $old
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
preview-homefile-17 -
n-mac2 mac-2
$other-net -
bridge -
EOF

cat > "$T/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
# Lists from $T/<kind>; `rm` removes a line; everything else is logged.
T=$FAKE_DOCKER
echo "docker $*" >> "$T/log"
kind=; case "$1" in ps|rm) kind=containers ;; volume) kind=volumes; shift ;; network) kind=networks; shift ;; image) kind=images; shift ;; rmi) kind=images ;; esac
case "$kind $1" in
  "containers ps") case "$*" in *'{{.Image}}'*) while read -r _ _ img; do [ -n "$img" ] && echo "$img"; done < "$T/containers"; exit 0 ;; esac ;;
  "images inspect")
    shift; printf '['; sep=
    for a in "$@"; do t=$(grep "^$a " "$T/images" | cut -d' ' -f2) || continue
      printf '%s{"RepoTags":["%s"],"Created":"%s","Metadata":{"LastTagTime":"%s"}}' "$sep" "$a" "$t" "$t"; sep=,; done
    printf ']\n'; exit 0 ;;
  "images rmi") grep -q "^$2 " "$T/images" || exit 1; grep -v "^$2 " "$T/images" > "$T/tmp"; mv "$T/tmp" "$T/images"; exit 0 ;;
esac
case "$1" in
  ps|ls)
    want=; for a in "$@"; do case "$a" in label=io.poweredbycheese.runner=*) want=${a#label=io.poweredbycheese.runner=} ;; esac; done
    while read -r name label _; do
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
export PATH=$T/bin:$PATH FAKE_DOCKER=$T CI_STATE_DIR=$T/state
mkdir -p "$T/state"
fail() { echo "FAIL: $*"; exit 1; }
gone() { grep -q "^$2 " "$T/$1" && fail "$1 $2 was not removed"; true; }
kept() { grep -q "^$2 " "$T/$1" || fail "$1 $2 was removed"; }

echo "1. Without a checkout (job-started): only what is labelled mac-2"
touch "$T/state/mac.busy"
CI_RUNNER=mac-2 bash "$cleanup"
rm "$T/state/mac.busy"
gone containers c-semgrep-mac2; gone volumes v-anon-mac2; gone networks n-mac2
kept containers "$run-smoke"; kept containers c-semgrep-mac; kept volumes trivy-mac-2-cache

echo "1a. Another runner busy: no old CI image is touched"
touch "$T/state/mac.busy" "$T/state/mac-2.busy"
CI_RUNNER=mac-2 bash "$cleanup"
kept images hp-0badcafe-site:abc; kept images ghcr.io/garyvalley/homefile/nuxt:x
rm "$T/state/mac.busy"
CI_RUNNER=mac-2 bash "$cleanup"

echo "1b. All others idle: old CI images of any runner go; recent, in-use and the Mac's own stay"
gone images hp-0badcafe-site:abc; gone images ghcr.io/garyvalley/homefile/nuxt:x
kept images "$other-site:abc"; kept images ghcr.io/poweredbycheese76/chartbench/app:new
kept images ghcr.io/poweredbycheese76/cyclingvigilante/app:inuse; kept images G-dev-thing:latest; kept images postgres:16
kept images "$run-site:abc"

echo "2. With the checkout (job-completed): also what is named after its \$(RUN)"
CI_RUNNER=mac-2 bash "$cleanup" "$ws"
gone containers "$run-smoke"; gone containers "${run}_web_1"; gone volumes "${run}_pbdata"; gone networks "${run}_default"
kept volumes "$run-node-cache"
gone images "$run-site:abc"; kept images "$other-site:abc"

echo "3. Nothing of another runner's job or of the Mac's own"
kept containers c-semgrep-mac; kept containers "$other-smoke"; kept containers G-dev-postgres
kept volumes "$other-data"; kept volumes trivy-cache; kept volumes G-dev-data; kept volumes trivy-mac-2-cache
kept networks "$other-net"; kept networks bridge
grep -q 'network prune -f --filter until=24h' "$T/log" || fail "unused networks not pruned by age"
grep -E 'network prune -f$|container prune|volume prune|image prune -a|image prune .*--all' "$T/log" && fail "pruned something shared"

echo "3a. A pull request's preview (bin/preview) outlives the job that made it"
kept containers preview-homefile-17-nuxt; kept images preview-homefile-17-nuxt:abc; kept networks preview-homefile-17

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
