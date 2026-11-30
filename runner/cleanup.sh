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
# rule can match another runner's job. Kept: *-cache volumes (trivy's
# database), tagged images, build cache under a week old.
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
  fi
fi

# Shared leftovers that no running job can be using: unused networks made over
# a day ago (a fresh one may be about to get its containers), dangling images,
# old build cache. BuildKit never prunes cache a build is using.
docker network prune -f --filter until=24h >/dev/null 2>&1
docker image prune -f >/dev/null 2>&1
docker builder prune -f --filter until=168h >/dev/null 2>&1
exit 0
