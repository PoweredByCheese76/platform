# Platform

The shared CI, runner and weekly queue for every PoweredByCheese76 app. Design and contract: README.md.
~/dev/CLAUDE.md applies too, and RULES.md (the rules every repository shares: `queue/rules-sync.sh` copies them into each app's CLAUDE.md).

## Stack
GitHub Actions reusable workflow (`.github/workflows/app-ci.yml`) + composite action (`.github/actions/setup`) · `ci.mk` included by every app's Makefile · org runners on the Mac mini (`mac` in `~/dev/platform/runner`, `mac-N` in `~/dev/platform/runner-N`, label `ci`), one job each, several at once · LaunchAgents `com.garyvalley.ci-weekly` (weekly pass) and `com.garyvalley.site-sync` (homepage listings from each app's `site.env`, every 5 min) and `com.garyvalley.watch` (the watcher, every 5 min).

## Commands
- `make ci` (actionlint, shellcheck, plist lint, the site-sync and runner-cleanup tests, gitleaks, Semgrep, Trivy).
- `queue/weekly.sh [app ...]` runs the weekly pass now; log in `~/dev/platform/artifacts/weekly.log`.
- `queue/site-sync.sh` brings the homepage's product listings in step with each app's `site.env` now; log in `~/dev/platform/artifacts/site-sync.log`.
- `bin/secrets` shows which repositories' GitHub secrets are out of step with the store on the mini; change one with `bin/secrets set NAME` and `push` (README, The secrets store), never with `gh secret set` by hand.
- `watch/watch.mjs --dry-run` shows what the watcher sees now, `--test` sends a test email; log in `~/dev/platform/artifacts/watch.log`.
- `live/signed-in APP` signs in to the live app as the test account (README, The signed-in check); it signs in for real, so run it only to check a deploy.
- `bin/preview down APP PR` removes a pull request's preview by hand; `bin/preview sweep` drops those of closed PRs (LaunchAgent `com.garyvalley.preview-sweep`; log `~/dev/platform/artifacts/preview-sweep.log`).
- Runners: `cd ~/dev/platform/runner && ./svc.sh status|stop|start` (and `runner-2`, `runner-3`, …). Add one: `runner/install.sh ~/dev/platform/runner N` (README).

## Workflow
- Apps call `app-ci.yml@main`: a merge here changes every app's CI at once, so test a change on one app's branch first (point its stub at your branch, then back).
- New app: `bin/new-app <name> "<Title>"` (repo, stub, ci.env, site.env, Makefile, CLAUDE.md, apps.txt and Cheese ID client PRs), then NEW-APP.md for the rest.

## Gotchas
- The runners, the weekly pass and site-sync live on the Mac mini, which is also where code is edited since 2026-12-05. Never switch `~/dev/platform/repo` (or `~/dev/homepage/repo`) off `main`: the runner hooks and site-sync run from them and repo-sync keeps them current. Make changes in a worktree.
- The mini's runners need, besides Docker Desktop: Homebrew `node@24` (keg-only, on the runner's `.path`), pnpm, kubectl, shellcheck, actionlint, `python@3.13` (its `libexec/bin` ahead of brew's newer python3), `gettext` (envsubst), `age`, `zstd` (actions/cache restores `.tzst`), and `~/.local/bin/trivy-bin/trivy` (the cached copy restores to the wrong folder; copy it from a working Mac).
- On a new Mac: Docker Desktop's "Use containerd for pulling and storing images" must be off (concurrent pulls fail with "failed commit on ref"), "Allow the default Docker socket" on, and macOS Settings → Privacy & Security → Local Network must allow the runner, or deploys fail with "no route to host" to the cluster API.
- `gh` over SSH to the mini fails (its keychain is locked to SSH sessions); LaunchAgents there can use it. Test with `launchctl submit` on the mini, not plain ssh.
- Jobs run in parallel on several runners that share one Docker Desktop. A runner's cleanup (`runner/cleanup.sh`) removes only what is labelled with its name (`$(CI_LABEL)`) or named after the job's `$(RUN)`; never add a global prune or "before/after" diff (it deletes the other runners' containers mid-job). Keep `*-cache` volumes (trivy's database, one per runner).
- In an app's Makefile: name containers and volumes `$(RUN)-…` or add `$(CI_LABEL)`; never a fixed `container_name:` or fixed host port (two runs of one app can be running at once): publish `127.0.0.1::PORT` and read it with `docker port`. A job that can't avoid them runs on `[self-hosted, ci, solo]` (only runner `mac` has `solo`).
- Give a preview's containers only `$(PREVIEW_RUN)` and `$(PREVIEW)-…` names, never `$(CI_LABEL)` or `$(RUN)-…`: the runner's cleanup would remove them when the job ends.
- Add apps to the end of `apps.txt` only: a preview's port comes from its app's line there.
- GHCR paths must be lowercase: use `IMAGE_PREFIX` (setup action / ci.mk), never `ghcr.io/$GITHUB_REPOSITORY`.
- macOS runs `run:` steps with bash 3.2: no `${x,,}`, `mapfile` or associative arrays.
- Deploy secrets reach `make deploy` as `DEPLOY_SECRETS` JSON; read one with `$PLATFORM/bin/secret NAME`.
- From a LaunchAgent the cluster's LAN address has no route (macOS Local Network privacy); the watcher goes over Tailscale, with the address in `secrets/watch.json`.
- The repo is public (so public CyclingVigilante can call it): never commit a secret, hostname inventory or kubeconfig.
- The stub's `id-token: write` lets `cve/report.mjs` prove to the admin which app sent its CVEs (README, The CVE report). Every app's stub needs it before `app-ci.yml` asks for it, or every run fails at startup. The admin accepts only `app-ci.yml@refs/heads/main`.
- The stub skips fork PRs; never remove that `if:` (public repos would run strangers' code on the Mac).
