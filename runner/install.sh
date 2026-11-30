#!/usr/bin/env bash
# Sets up the organization's one Mac runner in ~/dev/platform/runner and starts
# it as a LaunchAgent. Every app's jobs run on it ([self-hosted, ci]), one at a
# time, and the hooks in this folder clean up after each job.
#
#   runner/install.sh SOURCE_RUNNER_DIR < registration-token
#
# SOURCE_RUNNER_DIR: an installed actions runner to copy the binaries from
# (e.g. ~/dev/homepage/runner); the runner updates itself after that. The
# registration token (one hour, one use) comes from the organization's
# Settings → Actions → Runners → New runner, or
# `gh api -X POST orgs/PoweredByCheese76/actions/runners/registration-token -q .token`.
set -euo pipefail
src=${1:?usage: install.sh SOURCE_RUNNER_DIR < registration-token}
here=$(cd "$(dirname "$0")" && pwd -P)
dest=$(cd "$here/../.." && pwd -P)/runner
# pbpaste gives no trailing newline, so read "fails" at EOF: keep what it read.
# The whole `./config.sh --url ... --token XXX` line from GitHub's page works too.
IFS= read -r token || true
case "$token" in *--token*) token=$(printf '%s' "$token" | sed 's/.*--token[[:space:]]*//; s/[[:space:]].*//') ;; esac
token=$(printf '%s' "$token" | tr -d '[:space:]')
[ -n "$token" ] || { echo "no registration token on stdin" >&2; exit 2; }
echo "Setting up the runner in $dest"

mkdir -p "$dest"
if [ ! -x "$dest/config.sh" ]; then
  for f in bin externals config.sh env.sh run.sh run-helper.sh.template runsvc.sh safe_sleep.sh svc.sh; do
    [ -e "$src/$f" ] && cp -R "$src/$f" "$dest/"
  done
fi

# Docker: its own config (no keychain helper, placeholder sign-in) and its
# own buildx folder, never shared with another runner.
mkdir -p "$dest/docker-config/buildx" "$dest/state"
for d in cli-plugins contexts; do
  [ -d "$src/docker-config/$d" ] && [ ! -e "$dest/docker-config/$d" ] && cp -R "$src/docker-config/$d" "$dest/docker-config/"
done
printf '{"auths":{"placeholder.invalid":{}}}\n' > "$dest/docker-config/config.json"

cat > "$dest/.env" <<ENV
LANG=en_US.UTF-8
ACTIONS_RUNNER_HOOK_JOB_STARTED=$here/job-started.sh
ACTIONS_RUNNER_HOOK_JOB_COMPLETED=$here/job-completed.sh
DOCKER_CONFIG=$dest/docker-config
RUNNER_STATE=$dest/state
ENV

cd "$dest"
if [ -f .runner ]; then
  echo "Already registered; restarting it with this configuration."
  ./svc.sh stop >/dev/null 2>&1 || true
  ./svc.sh start
  exit 0
fi
./config.sh --unattended --replace --url https://github.com/PoweredByCheese76 \
  --token "$token" --name mac --labels ci --work _work
./svc.sh install
./svc.sh start
