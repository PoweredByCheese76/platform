# Platform

The shared CI, runner and weekly queue for every PoweredByCheese76 app. Design and contract: README.md.
~/dev/CLAUDE.md applies too.

## Stack
GitHub Actions reusable workflow (`.github/workflows/app-ci.yml`) + composite action (`.github/actions/setup`) · `ci.mk` included by every app's Makefile · org runners on the Mac (`mac` in `~/dev/platform/runner`, `mac-N` in `~/dev/platform/runner-N`, label `ci`), one job each, several at once · LaunchAgents `com.garyvalley.ci-weekly` (weekly pass) and `com.garyvalley.site-sync` (homepage listings from each app's `site.env`, every 5 min).

## Commands
- `make ci` (actionlint, shellcheck, plist lint, the site-sync and runner-cleanup tests, gitleaks, Semgrep, Trivy).
- `queue/weekly.sh [app ...]` runs the weekly pass now; log in `~/dev/platform/artifacts/weekly.log`.
- `queue/site-sync.sh` brings the homepage's product listings in step with each app's `site.env` now; log in `~/dev/platform/artifacts/site-sync.log`.
- Runners: `cd ~/dev/platform/runner && ./svc.sh status|stop|start` (and `runner-2`, `runner-3`, …). Add one: `runner/install.sh ~/dev/platform/runner N` (README).

## Workflow
- Apps call `app-ci.yml@main`: a merge here changes every app's CI at once, so test a change on one app's branch first (point its stub at your branch, then back).
- New app: copy `templates/app-ci-stub.yml` to `.github/workflows/ci.yml`, `templates/ci.env` and `templates/site.env`, add `app: <repo>` to its homepage product page, include `ci.mk` in its Makefile, list it in `apps.txt` and `~/dev/renovate/config.js`.

## Gotchas
- Jobs run in parallel on several runners that share one Docker Desktop. A runner's cleanup (`runner/cleanup.sh`) removes only what is labelled with its name (`$(CI_LABEL)`) or named after the job's `$(RUN)`; never add a global prune or "before/after" diff (it deletes the other runners' containers mid-job). Keep `*-cache` volumes (trivy's database, one per runner).
- In an app's Makefile: name containers and volumes `$(RUN)-…` or add `$(CI_LABEL)`; never a fixed `container_name:` or fixed host port (two runs of one app can be running at once): publish `127.0.0.1::PORT` and read it with `docker port`. A job that can't avoid them runs on `[self-hosted, ci, solo]` (only runner `mac` has `solo`).
- GHCR paths must be lowercase: use `IMAGE_PREFIX` (setup action / ci.mk), never `ghcr.io/$GITHUB_REPOSITORY`.
- macOS runs `run:` steps with bash 3.2: no `${x,,}`, `mapfile` or associative arrays.
- Deploy secrets reach `make deploy` as `DEPLOY_SECRETS` JSON; read one with `$PLATFORM/bin/secret NAME`.
- The repo is public (so public CyclingVigilante can call it): never commit a secret, hostname inventory or kubeconfig.
- The stub skips fork PRs; never remove that `if:` (public repos would run strangers' code on the Mac).
