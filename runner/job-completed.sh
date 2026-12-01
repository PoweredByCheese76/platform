#!/usr/bin/env bash
# Runs after every job on each of the organization's Mac runners
# (ACTIONS_RUNNER_HOOK_JOB_COMPLETED in the runner's .env), however the job
# ended, so each job starts from nothing: it removes the containers, volumes
# networks and images this runner's job made (cleanup.sh: only this runner's,
# since other runners' jobs run alongside on the same Docker), old CI images
# and build cache, the job's checkout, and any sign-in the job left in this
# runner's Docker config. *-cache volumes (trivy's database) survive.
# The runner starts hooks with `bash -e -o pipefail`: cleanup must never fail a
# job, so a step that finds nothing to remove is not an error.
set +e -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
ws=${GITHUB_WORKSPACE:-}

# Not busy any more (job-started.sh), then Docker, before the checkout goes:
# cleanup.sh reads the app's Makefile from it.
runner=${CI_RUNNER:-${RUNNER_NAME:-}}
[ -n "$runner" ] && rm -f "${CI_STATE_DIR:-$HOME/dev/platform/artifacts/runners}/$runner.busy"
"$here/cleanup.sh" "$ws"

# The job's checkout, only if it is where this runner keeps checkouts
# (CI_RUNNER_DIR from runner/install.sh; the first runner's folder before it).
root=${CI_RUNNER_DIR:-$here/../../runner}
work=$(cd "$root/_work" 2>/dev/null && pwd -P)
if [ -n "$ws" ] && [ -n "$work" ] && [ -d "$ws" ]; then
  case "$(cd "$ws" && pwd -P)" in "$work"/?*/?*) find "$ws" -mindepth 1 -delete 2>/dev/null ;; esac
fi

# A job's `docker login` leaves its GITHUB_TOKEN here; once the job ends the
# token is dead and ghcr.io refuses every later pull with it, even of public
# images. Put the placeholder back (an empty auths would send Docker to the
# keychain, which a LaunchAgent can't open).
printf '{"auths":{"placeholder.invalid":{}}}\n' > "${DOCKER_CONFIG:?set in the runner .env}/config.json"
exit 0
