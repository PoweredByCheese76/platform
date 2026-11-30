#!/usr/bin/env bash
# Runs after every job on the organization's Mac runner
# (ACTIONS_RUNNER_HOOK_JOB_COMPLETED in the runner's .env), however the job
# ended, so each job starts from nothing: it removes the containers, volumes
# and networks the job made (job-started.sh noted what was there before),
# the job's checkout, and any sign-in the job left in Docker's config. Caches
# survive: *-cache volumes (trivy's database), build cache under a week old,
# tagged images.
# The runner starts hooks with `bash -e -o pipefail`: cleanup must never fail a
# job, so a step that finds nothing to remove is not an error.
set +e -uo pipefail
state=${RUNNER_STATE:?set in the runner .env}

if [ -f "$state/containers" ]; then
  docker ps -aq --no-trunc 2>/dev/null | sort | comm -13 "$state/containers" - |
    xargs docker rm -f >/dev/null 2>&1
fi
if [ -f "$state/volumes" ]; then
  docker volume ls -q 2>/dev/null | sort | comm -13 "$state/volumes" - |
    grep -v -- '-cache$' | xargs docker volume rm -f >/dev/null 2>&1
fi
docker network prune -f >/dev/null 2>&1
docker image prune -f >/dev/null 2>&1
docker builder prune -f --filter until=168h >/dev/null 2>&1

# The job's checkout, only if it is where the runner keeps checkouts.
ws=${GITHUB_WORKSPACE:-}
work=$(cd "$(dirname "$0")/../../runner/_work" 2>/dev/null && pwd -P)
if [ -n "$ws" ] && [ -n "$work" ] && [ -d "$ws" ]; then
  case "$(cd "$ws" && pwd -P)" in "$work"/?*/?*) find "$ws" -mindepth 1 -delete 2>/dev/null ;; esac
fi

# A job's `docker login` leaves its GITHUB_TOKEN here; once the job ends the
# token is dead and ghcr.io refuses every later pull with it, even of public
# images. Put the placeholder back (an empty auths would send Docker to the
# keychain, which a LaunchAgent can't open).
printf '{"auths":{"placeholder.invalid":{}}}\n' > "${DOCKER_CONFIG:?set in the runner .env}/config.json"
exit 0
