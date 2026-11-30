# Platform

The shared CI, runner and weekly queue for every PoweredByCheese76 app. Design and contract: README.md.
~/dev/CLAUDE.md applies too.

## Stack
GitHub Actions reusable workflow (`.github/workflows/app-ci.yml`) + composite action (`.github/actions/setup`) · `ci.mk` included by every app's Makefile · one org runner on the Mac (`~/dev/platform/runner`, label `ci`) · LaunchAgents `com.garyvalley.ci-weekly` (weekly pass) and `com.garyvalley.site-sync` (homepage listings from each app's `site.env`, every 5 min).

## Commands
- `make ci` (actionlint, shellcheck, plist lint, the site-sync test, gitleaks, Semgrep, Trivy).
- `queue/weekly.sh [app ...]` runs the weekly pass now; log in `~/dev/platform/artifacts/weekly.log`.
- `queue/site-sync.sh` brings the homepage's product listings in step with each app's `site.env` now; log in `~/dev/platform/artifacts/site-sync.log`.
- Runner: `cd ~/dev/platform/runner && ./svc.sh status|stop|start`.

## Workflow
- Apps call `app-ci.yml@main`: a merge here changes every app's CI at once, so test a change on one app's branch first (point its stub at your branch, then back).
- New app: copy `templates/app-ci-stub.yml` to `.github/workflows/ci.yml`, `templates/ci.env` and `templates/site.env`, add `app: <repo>` to its homepage product page, include `ci.mk` in its Makefile, list it in `apps.txt` and `~/dev/renovate/config.js`.

## Gotchas
- Runner jobs run one at a time; `job-started.sh`/`job-completed.sh` remove everything a job made in Docker and its checkout. Keep `*-cache` volumes (trivy's database).
- GHCR paths must be lowercase: use `IMAGE_PREFIX` (setup action / ci.mk), never `ghcr.io/$GITHUB_REPOSITORY`.
- macOS runs `run:` steps with bash 3.2: no `${x,,}`, `mapfile` or associative arrays.
- Deploy secrets reach `make deploy` as `DEPLOY_SECRETS` JSON; read one with `$PLATFORM/bin/secret NAME`.
- The repo is public (so public CyclingVigilante can call it): never commit a secret, hostname inventory or kubeconfig.
- The stub skips fork PRs; never remove that `if:` (public repos would run strangers' code on the Mac).
