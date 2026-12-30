# Platform

The one CI pipeline, the CI runners and the weekly check for every
Powered by Cheese app. Each app (Homefile, Cheddar, Chartbench, Space Tasking,
CyclingVigilante, Whey, Gather, Woodworking and the home page) is a sub-system: it
keeps its own repository and its own build and deploy configuration, and runs
the same checks, by the same rules, on the same Mac (a Mac mini kept on at home).

```
 push / PR / weekly pass
          │
          ▼
 <app>/.github/workflows/ci.yml  ── stub, identical in every app
          │ uses
          ▼
 platform/.github/workflows/app-ci.yml   ── the rules: jobs, gates, automerge, deploy
          │ each job: make <target>          (app Makefile + platform ci.mk)
          ▼
 org runners on the Mac mini  [self-hosted, ci]  ── one job each, several at once, each cleans only its own
          │ main only, `make deploy` with the app's k8s/ and KUBE_CONFIG
          ▼
 Raspberry Pi cluster  ── production containers only
```

## Installation and deployment

Needs: the Mac mini (never asleep: `pmset sleep 0`, restart after a power cut),
Docker Desktop, `gh` signed in as an organization owner, and an installed
actions runner to copy binaries from. The apps' jobs also call, on the Mac
itself: Homebrew `node@24`, pnpm, kubectl, shellcheck, actionlint,
`python@3.13`, `gettext`, `age` and `zstd`. Run `install.sh` with
`/opt/homebrew/opt/node@24/bin` and `/opt/homebrew/opt/python@3.13/libexec/bin`
first on `PATH`: the runner keeps the `PATH` it was configured with.

On a new Mac, before the first job:
- Docker Desktop → Settings: General, "Use containerd for pulling and storing
  images" off (with it, jobs pulling one image at once fail); Advanced, "Allow
  the default Docker socket to be used" on; Resources, 8 GB or more.
- macOS Settings → Privacy & Security → Local Network: allow the runner, or
  `make deploy` can't reach the cluster ("no route to host").
- Copy `~/.local/bin/trivy-bin` from a Mac that has it: Trivy's cached binary
  restores to the wrong folder on a Mac that never installed it.

1. **Runner.** Get a registration token (one hour, one use) from
   <https://github.com/organizations/PoweredByCheese76/settings/actions/runners/new>
   and run, pasting it on stdin:
   ```sh
   pbpaste | ~/dev/platform/repo/runner/install.sh ~/dev/homepage/runner
   ```
   It sets up `~/dev/platform/runner` (name `mac`, label `ci`) as a LaunchAgent,
   with its own Docker config and the cleanup hooks. Then allow public
   repositories in the runner group (Settings → Actions → Runner groups →
   Default), for CyclingVigilante.

   More runners run more jobs at once (4 since 2026-12-13: with 3, a week's
   jobs waited 392 hours and ran for 62). Each needs Docker Desktop memory for
   a build: 8 GB in Settings → Resources holds four.
   Runner N is `mac-N` in `~/dev/platform/runner-N`, with binaries and `PATH`
   copied from the first:
   ```sh
   for n in 2 3 4; do
     gh api -X POST orgs/PoweredByCheese76/actions/runners/registration-token -q .token |
       ~/dev/platform/repo/runner/install.sh ~/dev/platform/runner $n
   done
   ```
   Running it again for an installed runner (`… install.sh ~/dev/platform/runner N
   < /dev/null`) restarts it with the current configuration.
2. **Weekly pass** (Fridays 11:00).
   ```sh
   cp ~/dev/platform/repo/queue/com.garyvalley.ci-weekly.plist ~/Library/LaunchAgents/
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.garyvalley.ci-weekly.plist
   ```
3. **Site listing sync** (every 5 minutes; Site listings below).
   ```sh
   cp ~/dev/platform/repo/queue/com.garyvalley.site-sync.plist ~/Library/LaunchAgents/
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.garyvalley.site-sync.plist
   ```
4. **Preview sweep** (every 5 minutes; Previews below). Needs the Tailscale app
   signed in on the Mac, with MagicDNS and HTTPS certificates on for the tailnet.
   ```sh
   cp ~/dev/platform/repo/queue/com.garyvalley.preview-sweep.plist ~/Library/LaunchAgents/
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.garyvalley.preview-sweep.plist
   ```
5. **The watcher** (every 5 minutes; The watcher below). Its settings,
   `~/dev/platform/secrets/watch.json`, and its check-in key are on the Mac
   mini only.
   ```sh
   cp ~/dev/platform/repo/watch/com.garyvalley.watch.plist ~/Library/LaunchAgents/
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.garyvalley.watch.plist
   ```
6. **Each app** (App contract below), then retire that app's old per-repo runner.

Nothing here deploys: the platform builds no images (`ci.env`).

### Secrets

None live in this repository; it is public. The apps' come from the secrets store
(below). The platform's own:

| Secret | Where | For |
| --- | --- | --- |
| Runner registration token | pasted once into `install.sh`, never stored | registering the runner |
| `KUBE_CONFIG` | each app's `production` environment secret | `make deploy` |
| App deploy secrets (`CLOUDFLARE_TUNNEL_TOKEN`, …) | each app's `production` environment | the app's deploy script, via `bin/secret` |
| `GHCR_PULL_TOKEN` | each app's repository secret (a classic token of garyvalley's with only `read:packages`; GitHub Free gives private repositories no organization secrets) | the `ghcr` image-pull Secret the deploy writes; without it, the job's `GITHUB_TOKEN`, which dies with the job |
| Renovate token | `~/dev/renovate/secrets/renovate-token.txt` | update PRs |
| `gh` sign-in | the Mac mini's keychain | the weekly pass, the site listing sync and the watcher |
| Mailjet API key pair | `~/dev/.secrets/mailjet-keys.txt` | the watcher's emails |
| Check-in key (Ed25519) | `~/dev/platform/secrets/heartbeat-key.pem`; its public half is the homepage's `HEARTBEAT_KEY` | proves to the status service that the mini is alive |

Every app passes its secrets to `app-ci.yml@main` (`secrets: inherit`), so
whoever can change this repository's `main` can reach every app's secrets.
`main` is protected: changes only through a pull request, no force pushes, no
deletion; only organization owners can write here.

## Usage

- **Change a rule for every app:** edit `app-ci.yml` or `ci.mk` here and open a
  PR. Apps call `@main`, so the merge changes every app's next run. Try a risky
  change on one app first by pointing its stub at your branch.
- **Run more (or fewer) jobs at once:** add a runner (Installation, step 1), or
  stop one with `./svc.sh stop` in its folder.
- **Run CI locally:** `make ci` in any app (with `~/dev/platform/repo` checked out).
- **Change where an app shows on poweredbycheese.com** (its hobby, or live,
  beta or building): edit `site.env` in the app's repository and merge it. The
  homepage pull request follows within 5 minutes (`queue/site-sync.sh` to run it now).
- **Run the weekly pass now:** `queue/weekly.sh` (or `queue/weekly.sh cheddar`).
- **Add an app:** `bin/new-app <name> "<Title>"`, then the rest of NEW-APP.md
  (the whole checklist, with why each step exists).

## System design and architecture

### The rules (`app-ci.yml`)

Every app runs these jobs, in this shape (five runner slots a run, plus automerge or deploy: the small scans share one job and the image steps another, since waiting for a runner costs more than the scans themselves):

| Job | Runs | Target |
| --- | --- | --- |
| config | always | reads `ci.env`; `bin/ci-changes.sh` decides whether code changed (below) |
| verify | always | `make verify` (lint, typecheck, tests, build) |
| checks | always | `make audit`, `make secret-scan` (gitleaks, whole history; ci.mk), `make sast` (Semgrep; ci.mk): one job, each step runs even if an earlier one failed |
| image | code changed | `IMAGES=true`: `make images`, `make smoke`, then on the default branch `make push` to GHCR. Every app: `make trivy` (dependencies via `trivy-fs`, each image via `trivy-image`) |
| integration | code changed, `INTEGRATION=true` or `solo` | `make integration`: tests against the whole app in containers (browser suites, API tests against the real backend, ZAP). `solo` runs it on runner `mac` only |
| live | weekly pass, `DEPLOY=true` | `make live` if the app has it: checks against production |
| automerge | same-repo PR, all green | squash-merge, then start the default branch's run; never a PR that touches `.github/workflows/` |
| release | default branch, not a PR, not a rescan, all green, `RELEASE=true` in ci.env | tags `v<VERSION>` (the `VERSION` file) at that commit if the tag is new; a library such as Rind releases by a PR that changes `VERSION` |
| deploy | default branch, not a PR, not a rescan, all green, code changed, `DEPLOY=true`, `DEPLOY_ENABLED=true` | `bin/check-secrets` (each credential tried against its service; a refused one stops the deploy), `make deploy` in the `production` environment, then `live/signed-in` |

**Documentation-only changes** skip the image, integration and deploy jobs
(verify and the checks still run). `bin/ci-changes.sh` compares a pull request
with its base, and a run of the default branch with the commit last deployed
to production (so a docs change never hides an earlier code change that wasn't
deployed). Documentation is `ci.env`'s `DOCS`, an extended regex on the path,
by default Markdown at the root and `docs/`; the homepage, whose content is
Markdown, keeps the default. A weekly rescan always checks everything.

Pull requests from forks never run (the stub's `if:`), so a public repository
never runs a stranger's code on the Mac.

**The CVE report.** Each Trivy scan (`trivy-fs`, every `trivy-image`) runs a
second time from the database it just fetched, writing JSON to `.ci/cve/`
(`fs.json`, `image-<name>.json`) with the findings a `.trivyignore` skips;
that pass never changes the scan's result. On the default branch (pushes and
the weekly pass, never pull requests) the image job's next step,
`cve/report.mjs`, sends them to the admin's Vulnerabilities page
(admin.poweredbycheese.com/vulnerabilities), which ranks the CVEs that keep
turning up across the apps. It signs in with the job's GitHub Actions OIDC
token, which is why the stub grants `id-token: write`: no secret, and the
admin accepts only tokens from this repository's `app-ci.yml` on `main`, for
an app's main branch. A report that can't be sent is a warning on the run.

### App contract

Each app has:

- `.github/workflows/ci.yml`: a copy of `templates/app-ci-stub.yml`, unchanged.
- `ci.env`: `IMAGES` and `DEPLOY`, and optionally `INTEGRATION` and `DOCS`
  (`templates/ci.env`).
- `site.env`: `HOBBY` and `STATUS`, where it shows on the site (`templates/site.env`;
  Site listings below).
- A Makefile that starts with
  ```make
  APP := <repository name>
  PLATFORM ?= $(HOME)/dev/platform/repo
  include $(PLATFORM)/ci.mk
  ```
  and defines `verify`, `audit` and `trivy`, with `IMAGES=true` also
  `images`, `smoke`, `push` and `clean`, with `DEPLOY=true` `deploy`, and
  with `INTEGRATION=true` or `solo` `integration`. An
  app that runs an upstream image (pinned by digest in its `k8s/`) and builds
  none sets `IMAGES=false` and `DEPLOY=true`. Images
  are named `$(RUN)-<name>:$(TAG)` locally and `$(IMAGE_PREFIX)/<name>:$(TAG)`
  when pushed. `$(RETRY_PULL)` goes before every `docker build` and `docker pull`
  (`$(RETRY_PULL) docker build --pull …`): public registries limit how often the
  home's one address may pull, and it tries again then, and only then
  (`bin/retry-pull`). Containers and volumes a target makes are named `$(RUN)-<name>`
  or carry `$(CI_LABEL)`, so the runner's cleanup finds them; in CI, compose
  projects are already named `$(RUN)` (`COMPOSE_PROJECT_NAME`). Jobs of
  different apps run at the same time, so no fixed `container_name:` and no
  fixed host port: publish `127.0.0.1::<port>` and find it with `docker port`. `deploy` applies the app's `k8s/` with `KUBECONFIG`, waits for
  the rollout and checks the live site; it reads secrets with
  `$(PLATFORM)/bin/secret NAME`, or runs a script under
  `$(PLATFORM)/bin/deploy-env`, which sets every secret and repository or
  production-environment variable as an environment variable of its name. An optional `live` target checks production
  (deploy runs it after the rollout, and the weekly pass runs it on its own).
- Optional: a `preview` target, and its pull requests get a preview link (Previews below).
- Only production containers in `k8s/`: no CI, monitoring CronJobs or tools on the Pis.

`make ci` (from ci.mk) runs every check the workflow runs.

### The runner

Organization runners `mac`, `mac-2`, `mac-3`, … (label `ci`), in
`~/dev/platform/runner` and `~/dev/platform/runner-N`. Each runs one job at a
time, so jobs from every app share one queue and run as many at once as there
are runners: a run's checks run side by side, and two apps' runs no longer
wait for each other. Each runner has its own checkout folder and Docker
config; they share Docker Desktop's one engine.

So a runner's cleanup must never touch another runner's job (the per-app
runners were retired on 2026-11-30 because one runner's cleanup deleted the
others' containers). `runner/cleanup.sh`, run by `job-started.sh` and
`job-completed.sh`, removes only what it can prove is its own:

- anything labelled `io.poweredbycheese.runner=<runner>`: ci.mk's
  `$(CI_LABEL)` on every container it starts;
- anything named after the job's `$(RUN)` (`<app>-<hash of the checkout
  path>`): the app's own containers and volumes, and its compose project.

It also removes the job's own images (`$(RUN)-<name>`), and old data that no
running job can be using: unused networks over a day old, dangling images,
build cache unused for 3 days, and, only while no other runner has a job
running, CI images (per-checkout `<prefix>-<hash>-` names and
`ghcr.io/poweredbycheese76/…`) that no container uses and that were last
tagged over 6 hours ago. `job-started.sh` marks a runner busy in
`~/dev/platform/artifacts/runners/` and `job-completed.sh` clears it. It keeps
`*-cache` volumes (trivy's database, one per runner, since two trivy runs
can't share one) and never matches the Mac's own images or containers. Then
`job-completed.sh` empties the job's checkout and resets the runner's Docker
config to a placeholder, so a job's GHCR sign-in never outlives it. Anything a
job makes without the label or the name is left behind rather than risk
another job's: that is a leak to fix in the app's Makefile, never a reason
for a wider prune.

A job that can't share the Mac, because it uses fixed container names or
host ports, runs on `[self-hosted, ci, solo]` (`INTEGRATION=solo` in the
app's `ci.env`): only runner `mac` has the `solo` label, so those jobs take
turns while the rest run alongside.
Prefer fixing the job (`$(RUN)-` names, `127.0.0.1::<port>`) to adding `solo`.

A production deploy still never runs twice at once for one app (the stub's
`production` concurrency group).

### Previews

A pull request's `image` job ends by keeping the images it just built running
on the Mac mini (`bin/preview up`), at `https://<the Mac's tailnet name>:<port>/`,
and comments the link on the pull request. `tailscale serve` holds the
certificate and answers only devices on the owner's tailnet; behind it the
containers publish on the Mac's loopback alone. Each push starts the preview
afresh, and `bin/preview sweep` (LaunchAgent `com.garyvalley.preview-sweep`, log
`~/dev/platform/artifacts/preview-sweep.log`) removes it, its images and its
address within 5 minutes of the pull request closing. (Automerge's merges start
no workflow, so a `closed` trigger would miss them.)

A green pull request merges itself, and its preview goes with it: open it as a
**draft** to look before it ships, then mark it ready.

The app's Makefile says how to run it, in a `preview` target that retags the
images it needs (`docker tag $(RUN)-web:$(TAG) $(PREVIEW)-web:$(TAG)`, since the job
removes its own) and starts each container with `$(PREVIEW_RUN) --name
$(PREVIEW)-<name>`. That puts it on the preview's own network, labelled, read-only,
with no capabilities and 512 MB. One container publishes
`127.0.0.1:$(PREVIEW_PORT):<port>`; an app with a second origin publishes that on
`$(PREVIEW_PORT_2)`. The app's address is `https://$(PREVIEW_HOST):$(PREVIEW_PORT)`.

- **Data is throwaway**: tmpfs or a volume labelled like the containers, never a
  production secret, address or backup. The pull-request job has no
  production secrets to pass.
- **Sign-in**: Cheese ID accepts only the apps' real addresses, so it is off. An
  app with the tests' stand-in sign-in passes `TEST_SIGN_IN_TOKEN=$(PREVIEW_TOKEN)`
  and, instead of publishing a port itself, runs `$(PLATFORM)/bin/preview front
  <container>:<port>`: a proxy whose `/__preview/sign-in` link signs the
  visitor in as the test account.
- **Limits**: 6 at once (`PREVIEW_MAX`); a new one replaces the one started
  longest ago. A pull request keeps its port for life: 30000 + 1000 for each
  app before it in `apps.txt` + its number, so only add to the end of that file.
- A preview that can't start is a warning on the run, never a failed check.

`bin/preview down APP PR` removes one by hand.

### The weekly pass

`queue/weekly.sh`, Fridays 11:00 (Mac local time). Renovate still runs
Mondays 05:17, so the pass checks the week's merged updates and security
patches at the end of the week. It first runs the site
listing sync (below). Then, for each app in `apps.txt`, it starts
the app's CI on its default branch with `rescan=true` (every check, no
deploy), starting every app's run at once, then waits for them all. Apps
not yet on the shared CI are skipped. A failure shows a macOS notification and
is logged in `~/dev/platform/artifacts/weekly.log`.

### The secrets store

Every secret has one source: an encrypted file on the Mac mini,
`~/dev/platform/secrets/store.age`. `bin/secrets` pushes from it to each
repository's GitHub secrets, and the app's next deploy takes them on to the
cluster. It shows names, never values, and asks before it changes GitHub.

| To | Run |
| --- | --- |
| See what is out of step (changes nothing) | `bin/secrets` or `bin/secrets diff REPO` |
| Change a secret | `bin/secrets set NAME`, then `bin/secrets push` |
| Take new values from the projects' own secret files | `bin/secrets import` |
| Replace one that GitHub got some other way | `bin/secrets push REPO/production/NAME` |
| Use one in a script | `bin/secrets get NAME \| …` |

GitHub never shows a secret's value, so the store only vouches for what it
pushed itself: anything else is listed as *unproven* and left alone until
you push it by name.

- **Add a secret:** give it a name, its targets and, if it has one, its source
  file in `map.json` beside the store.
- **Not in the store:** a deployer's `KUBE_CONFIG` (made from the cluster) and
  Kanidm's client secrets (made by Kanidm, sent by cheese-id's
  `make kanidm-clients`). `map.json` says where each comes from.
- **The key**, `store.key` in the same folder, opens the store. Keep a copy of
  both off the mini: the store can't be opened without the key, nor rebuilt in
  full from GitHub.

### The watcher

Two watchers email G, and each watches the other:

| Who | Watches | How |
| --- | --- | --- |
| The homepage's status service, on the Pis | every app, Cheese ID, and the Mac mini | asks each app's address every 5 minutes; the mini checks in every 5, and is missed after 16 |
| `watch/watch.mjs`, on the mini | the Pis, every app's NAS backup, the CI runners, the status service, Cheese ID sign-up, the Claude app, the iPhone apps the mini installs | a LaunchAgent every 5 minutes |

One email when something stops and one when it is back, never a reminder.
Something is down at its second miss in a row (about 5 to 10 minutes; a
backup once it is 26 hours old). A check that can't run at all says so after
an hour. An email that couldn't be sent goes at the next pass. If the home's
internet is down, nothing can be sent until it is back.

A backup is any CronJob with `backup` in its name, so a new app's is watched
from its first deploy; apps that copy continuously are listed in `watch.json`.

**iPhone apps:** each app in `watch.json`'s `phones` (Whey Sync) is down when
its installed app's signature has 2 days or less left (a free Apple account
signs for 7 days and the mini reinstalls daily, so the reinstall is failing),
or when the app hasn't sent its server anything for 24 hours. `profile` is the
installed app's provisioning profile, which the app's install script copies
out; `synced` is a command run in `target` that prints the last sync's time.
`renew` is added to the signature email: what G does to renew it.

**Sign-up:** Kanidm forgets that public sign-up is on whenever it restarts.
At the second miss the watcher brings `~/dev/cheese-id/repo` up to date, runs
its `make kanidm-init` and emails how it went. It tries once per outage: the
repair signs in as the admins, and repeating a wrong password would lock them.

- What it sees now: `watch/watch.mjs --dry-run`. A test email: `--test`.
- Log: `~/dev/platform/artifacts/watch.log`; what it has told G:
  `~/dev/platform/artifacts/watch/state.json`.

### The signed-in check

After an app's deploy, `live/signed-in APP` signs in to the live site as a
person on an iPhone does: WebKit at Safari's size, "Continue with Cheese ID",
and the app must then know who it is, still after a reload, with no error on
the page. A failure turns the deploy job red; the new version stays up.

It covers the apps that need a sign-in and take any Cheese ID: Homefile,
Gather and Sat Track (the list is in `live/signed-in` and
`live/signed-in.mjs`). It can't see what only an admin or an invited person can.

The account is `signed-in-check`: an ordinary Cheese ID, in no group of ours,
with an address that can receive no mail. Each app keeps one account for it.
cheese-id's `make kanidm-test-person` makes it (`RESET=1` for a new password)
and puts its password and authenticator secret in the secrets store as
`test-cheese-id-password` and `test-cheese-id-totp`. Its Cheese ID session is
kept in `~/dev/platform/secrets/test-cheese-id-session.json`, so most runs
type no password. A failure leaves a picture in
`~/dev/platform/artifacts/signed-in-APP.png`.

### Shared rules (`RULES.md`)

`RULES.md` holds the rules every repository shares: how work moves, what
always needs G, the standing rules and what "done" means. `queue/rules-sync.sh`
copies it into each app's `CLAUDE.md` between two markers and opens a
`rules-sync` pull request where an app's copy differs (documentation only, so
automerge takes it). The weekly pass runs it; run it by hand after changing
`RULES.md` (`DRY_RUN=1` to see what would change). Never edit an app's copy.

### Site listings (`site.env`)

Each app says where it shows on poweredbycheese.com in `site.env` at the root
of its repository, in the same `KEY=value` form as `ci.env`:

```sh
HOBBY=coding     # the hobby page it is listed under: coding, cycling, woodworking, golf
STATUS=live      # live, beta or building (building shows no Open link)
```

The homepage keeps everything else about the product (its page, picture,
colours and order) and names the app in each page's front matter
(`app: <repository>`). `queue/site-sync.sh` reads every app's `site.env` from
its default branch and, where a page disagrees, sets its `status:` or moves it
to `content/<hobby>/`, on the homepage branch `site-sync`, and opens a pull
request (or comments on the open one). Homepage CI checks it and automerge
publishes it. It runs every 5 minutes (LaunchAgent
`com.garyvalley.site-sync`, log `~/dev/platform/artifacts/site-sync.log`) and
at the start of the weekly pass, which reports a failure in its notification.

It changes nothing it can't check: a missing `site.env` leaves the page as it
is, and an unknown hobby or status is logged as a failure. Moving a page to
another hobby changes its address, so that pull request also needs the page's
share card (`node scripts/make-share-cards.mjs`) and the site tests' product
list updated on its branch; the sync keeps adding to an open pull request
rather than replacing it, so those fixes stay.
