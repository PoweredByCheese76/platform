#!/usr/bin/env bash
# Removes what CI jobs on THIS runner left in Docker, and nothing that belongs
# to another runner's job or to anything else on the Mac. Several runners share
# one Docker Desktop and run jobs at the same time, so cleanup can't compare
# "before" and "after" (that removes the other jobs' containers); it removes
# only what it can prove is this runner's:
#
#   1. anything labelled io.poweredbycheese.runner=<this runner> (ci.mk adds
#      the label with $(CI_LABEL) to every container it starts);
#   2. with the job's checkout given, anything named after it: ci.mk's $(RUN),
#      <app>-<hash of the checkout path>, which also names the job's images,
#      its containers and (COMPOSE_PROJECT_NAME) its compose project; or an
#      app Makefile's own RUN of that form (hp-<hash>, ch-<hash>, ...).
#
# Each runner runs one job at a time in its own checkout folder, so neither
# rule can match another runner's job. Old data goes too (below): old CI
# images while no other runner is busy, dangling images, build cache unused
# for 3 days.
# Kept: *-cache volumes (trivy's database), every image or cache a job may be
# using now, and everything of G's own (never matched by name).
#
#   runner/cleanup.sh [CHECKOUT]
#
# The runner's .env sets CI_RUNNER (runner/install.sh). Called by
# job-started.sh and job-completed.sh; never fails.
set +e -uo pipefail
runner=${CI_RUNNER:-${RUNNER_NAME:-}}
ws=${1:-}

# One docker call per item: macOS xargs has no -r, and an empty list is normal.
each() { while IFS= read -r x; do [ -n "$x" ] && "$@" "$x" >/dev/null 2>&1; done; }
keep_caches() { grep -v -- '-cache$'; }

if [ -n "$runner" ]; then
  f=label=io.poweredbycheese.runner=$runner
  docker ps -aq --no-trunc --filter "$f" 2>/dev/null | each docker rm -fv
  docker volume ls -q --filter "$f" 2>/dev/null | keep_caches | each docker volume rm -f
  docker network ls -q --filter "$f" 2>/dev/null | each docker network rm
fi

# $(RUN) for this checkout, exactly as ci.mk computes it (the physical path
# hashed, after APP from the app's Makefile, or after the prefix of an app's
# own `RUN := hp-$(shell printf '%s' "$(CURDIR)" | shasum ...)`), and its
# lowercase form (compose's).
if [ -n "$ws" ] && [ -f "$ws/Makefile" ]; then
  # shellcheck disable=SC2016 # $(...) here is Make's, matched literally
  app=$(sed -n 's/^RUN[[:space:]]*:=[[:space:]]*\([A-Za-z0-9_.]*\)-\$(shell printf .%s. "\$(CURDIR)" | shasum.*/\1/p' "$ws/Makefile" | head -n 1)
  [ -n "$app" ] || app=$(sed -n 's/^APP[[:space:]]*:=[[:space:]]*//p' "$ws/Makefile" | head -n 1 | tr -d '[:space:]')
  dir=$(cd "$ws" && pwd -P)
  if [ -n "$app" ] && [ -n "$dir" ]; then
    run=$app-$(printf '%s' "$dir" | shasum | cut -c1-8)
    low=$(printf '%s' "$run" | tr '[:upper:]' '[:lower:]')
    # The name itself, or the name followed by - or _ (compose: run-web-1, run_default).
    mine() { grep -E "^($run|$low)([-_]|$)"; }
    docker ps -a --format '{{.Names}}' 2>/dev/null | mine | each docker rm -fv
    docker volume ls -q 2>/dev/null | mine | keep_caches | each docker volume rm -f
    docker network ls --format '{{.Name}}' 2>/dev/null | mine | each docker network rm
    # The job's own images ($(RUN)-<name>:<tag>): the next job builds its own.
    docker image ls --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | mine | each docker rmi
  fi
fi

# Old CI images from any runner: per-checkout names (<prefix>-<8 hex>-<name>)
# and GHCR names (ghcr.io/poweredbycheese76/..., the retired
# ghcr.io/garyvalley/...), used by no container and last tagged (or, where
# Docker keeps no tag time, created) over 6 hours ago. Only while no other
# runner has a job running (job-started.sh marks a runner busy in
# $CI_STATE_DIR; a mark over 6 hours old is a crashed job's): a cached
# rebuild can give a job's new image an old creation time, so an age alone
# can't prove that another job isn't using it. Nothing else on the Mac
# matches these names.
state=${CI_STATE_DIR:-$HOME/dev/platform/artifacts/runners}
others=$(find "$state" -name '*.busy' ! -name "${runner:-.}.busy" -mmin -360 2>/dev/null | head -n 1)
if [ -z "$others" ]; then
  list=$(mktemp "${TMPDIR:-/tmp}/ci-cleanup.XXXXXX")
  used=$(docker ps -a --format '{{.Image}}' 2>/dev/null)
  docker image ls --format '{{.Repository}}:{{.Tag}}' 2>/dev/null |
    grep -E '^([A-Za-z0-9_.]+-[0-9a-f]{8}-[^:]+|ghcr\.io/(poweredbycheese76|garyvalley)/[^:]+):[^<]' |
    while IFS= read -r img; do
      printf '%s\n' "$used" | grep -qxF "$img" || printf '%s\n' "$img"
    done > "$list"
  if [ -s "$list" ]; then
    # shellcheck disable=SC2046 # one image name per line, no spaces
    docker image inspect $(cat "$list") 2>/dev/null |
      python3 -I "$(dirname "$0")/old-images.py" $(( $(date +%s) - 21600 )) "$list" |
      sort -u | each docker rmi
  fi
  rm -f "$list"
fi

# Shared leftovers that no running job can be using: unused networks made over
# a day ago (a fresh one may be about to get its containers), dangling images,
# build cache unused for 3 days. BuildKit never prunes cache a build is using.
docker network prune -f --filter until=24h >/dev/null 2>&1
docker image prune -f >/dev/null 2>&1
docker builder prune -f --filter until=72h >/dev/null 2>&1
exit 0
