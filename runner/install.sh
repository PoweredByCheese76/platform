#!/usr/bin/env bash
# Sets up one of the organization's Mac runners and starts it as a LaunchAgent.
# Every app's jobs run on them ([self-hosted, ci]): each runner takes one job
# at a time, so N runners run N jobs at once. The hooks in this folder clean up
# after each job, touching only that runner's own (cleanup.sh).
#
#   runner/install.sh SOURCE_RUNNER_DIR [N] < registration-token
#
# N (default 1): runner 1 is `mac` in ~/dev/platform/runner, runner N is
# `mac-N` in ~/dev/platform/runner-N. Run it again for an installed runner to
# restart it with this configuration (the token is then not used).
# SOURCE_RUNNER_DIR: an installed actions runner to copy the binaries from
# (e.g. ~/dev/platform/runner); the runner updates itself after that. The
# registration token (one hour) comes from the organization's
# Settings → Actions → Runners → New runner, or
# `gh api -X POST orgs/PoweredByCheese76/actions/runners/registration-token -q .token`.
set -euo pipefail
src=${1:?usage: install.sh SOURCE_RUNNER_DIR [N] < registration-token}
n=${2:-1}
case "$n" in ''|*[!0-9]*|0) echo "N must be 1 or more" >&2; exit 2 ;; esac
here=$(cd "$(dirname "$0")" && pwd -P)
# Runner 1 also has the label `solo`: a job that needs fixed container names
# or host ports runs on [self-hosted, ci, solo], so only one runs at a time.
if [ "$n" = 1 ]; then name=mac dir=runner labels=ci,solo; else name=mac-$n dir=runner-$n labels=ci; fi
dest=$(cd "$here/../.." && pwd -P)/$dir
# pbpaste gives no trailing newline, so read "fails" at EOF: keep what it read.
# The whole `./config.sh --url ... --token XXX` line from GitHub's page works too.
IFS= read -r token || true
case "$token" in *--token*) token=$(printf '%s' "$token" | sed 's/.*--token[[:space:]]*//; s/[[:space:]].*//') ;; esac
token=$(printf '%s' "$token" | tr -d '[:space:]')
echo "Setting up runner $name in $dest"

mkdir -p "$dest"
if [ ! -x "$dest/config.sh" ]; then
  for f in bin externals config.sh env.sh run.sh run-helper.sh.template runsvc.sh safe_sleep.sh svc.sh; do
    [ -e "$src/$f" ] && cp -R "$src/$f" "$dest/"
  done
fi

# Docker: its own config (no keychain helper, placeholder sign-in) and its
# own buildx folder, never shared with another runner. The engine is shared.
mkdir -p "$dest/docker-config/buildx"
for d in cli-plugins contexts; do
  [ -d "$src/docker-config/$d" ] && [ ! -e "$dest/docker-config/$d" ] && cp -R "$src/docker-config/$d" "$dest/docker-config/"
done
printf '{"auths":{"placeholder.invalid":{}}}\n' > "$dest/docker-config/config.json"

cat > "$dest/.env" <<ENV
LANG=en_US.UTF-8
ACTIONS_RUNNER_HOOK_JOB_STARTED=$here/job-started.sh
ACTIONS_RUNNER_HOOK_JOB_COMPLETED=$here/job-completed.sh
DOCKER_CONFIG=$dest/docker-config
CI_RUNNER=$name
CI_RUNNER_DIR=$dest
ENV

cd "$dest"
if [ -f .runner ]; then
  echo "Already registered; restarting it with this configuration."
  ./svc.sh stop >/dev/null 2>&1 || true
  ./svc.sh start
  exit 0
fi
[ -n "$token" ] || { echo "no registration token on stdin" >&2; exit 2; }
./config.sh --unattended --replace --url https://github.com/PoweredByCheese76 \
  --token "$token" --name "$name" --labels "$labels" --work _work
# config.sh writes down the PATH of the shell it ran in: jobs need the one the
# first runner has (README, Installation), whoever runs this.
[ "$src" -ef "$dest" ] || [ ! -f "$src/.path" ] || cp "$src/.path" .path
./svc.sh install
./svc.sh start
