#!/usr/bin/env bash
# Runs before every job on each of the organization's Mac runners
# (ACTIONS_RUNNER_HOOK_JOB_STARTED in the runner's .env). Removes anything this
# runner's earlier jobs left in Docker (a job-completed hook that never ran, a
# Mac that slept mid-job), so each job starts from nothing. Other runners' jobs
# are never touched (cleanup.sh).
# The runner starts hooks with `bash -e -o pipefail`: cleanup must never fail a
# job, so a step that finds nothing to remove is not an error.
set +e -uo pipefail
"$(dirname "$0")/cleanup.sh" "${GITHUB_WORKSPACE:-}"
exit 0
