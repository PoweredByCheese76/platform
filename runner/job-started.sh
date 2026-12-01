#!/usr/bin/env bash
# Runs before every job on each of the organization's Mac runners
# (ACTIONS_RUNNER_HOOK_JOB_STARTED in the runner's .env). Removes anything this
# runner's earlier jobs left in Docker (a job-completed hook that never ran, a
# Mac that slept mid-job), so each job starts from nothing. Other runners' jobs
# are never touched (cleanup.sh).
# The runner starts hooks with `bash -e -o pipefail`: cleanup must never fail a
# job, so a step that finds nothing to remove is not an error.
set +e -uo pipefail
# This runner is busy until job-completed.sh: no other runner's cleanup
# removes old CI images meanwhile (cleanup.sh). Marked first, so another
# runner finishing a job while this one cleans up already sees it.
state=${CI_STATE_DIR:-$HOME/dev/platform/artifacts/runners}
runner=${CI_RUNNER:-${RUNNER_NAME:-}}
[ -n "$runner" ] && mkdir -p "$state" && touch "$state/$runner.busy"
"$(dirname "$0")/cleanup.sh" "${GITHUB_WORKSPACE:-}"
exit 0
