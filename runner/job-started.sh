#!/usr/bin/env bash
# Runs before every job on the organization's Mac runner
# (ACTIONS_RUNNER_HOOK_JOB_STARTED in the runner's .env). Notes which Docker
# containers and volumes already exist, so job-completed.sh removes exactly
# what this job made and nothing else.
# The runner starts hooks with `bash -e -o pipefail`: cleanup must never fail a
# job, so a step that finds nothing to remove is not an error.
set +e -uo pipefail
state=${RUNNER_STATE:?set in the runner .env}
mkdir -p "$state"
docker ps -aq --no-trunc 2>/dev/null | sort > "$state/containers" || : > "$state/containers"
docker volume ls -q 2>/dev/null | sort > "$state/volumes" || : > "$state/volumes"
exit 0
