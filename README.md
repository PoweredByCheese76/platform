# Platform

The one CI pipeline, the one CI runner and the weekly check for every
Powered by Cheese app. Each app (Homefile, Cheddar, Chartbench, Space Tasking,
CyclingVigilante, Habit Tracker, Gather and the home page) is a sub-system: it
keeps its own repository and its own build and deploy configuration, and runs
the same checks, by the same rules, on the same Mac.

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
 one org runner on the Mac  [self-hosted, ci]  ── one job at a time, wiped after each
          │ main only, `make deploy` with the app's k8s/ and KUBE_CONFIG
          ▼
 Raspberry Pi cluster  ── production containers only
```

## Installation and deployment

Needs: the Mac, Docker Desktop, shellcheck, `gh` signed in as an organization
owner, and an installed actions runner to copy binaries from.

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
4. **Each app** (App contract below), then retire that app's old per-repo runner.

Nothing here deploys: the platform builds no images (`ci.env`).

### Secrets

None live in this repository; it is public. Where each comes from:

| Secret | Where | For |
| --- | --- | --- |
| Runner registration token | pasted once into `install.sh`, never stored | registering the runner |
| `KUBE_CONFIG` | each app's `production` environment secret | `make deploy` |
| App deploy secrets (`CLOUDFLARE_TUNNEL_TOKEN`, …) | each app's `production` environment | the app's deploy script, via `bin/secret` |
| Renovate token | `~/dev/renovate/secrets/renovate-token.txt` | update PRs |
| `gh` sign-in | the Mac's keychain | the weekly pass and the site listing sync |

Every app passes its secrets to `app-ci.yml@main` (`secrets: inherit`), so
whoever can change this repository's `main` can reach every app's secrets.
`main` is protected: changes only through a pull request, no force pushes, no
deletion; only organization owners can write here.

## Usage

- **Change a rule for every app:** edit `app-ci.yml` or `ci.mk` here and open a
  PR. Apps call `@main`, so the merge changes every app's next run. Try a risky
  change on one app first by pointing its stub at your branch.
- **Run CI locally:** `make ci` in any app (with `~/dev/platform/repo` checked out).
- **Change where an app shows on poweredbycheese.com** (its hobby, or live,
  beta or building): edit `site.env` in the app's repository and merge it. The
  homepage pull request follows within 5 minutes (`queue/site-sync.sh` to run it now).
- **Run the weekly pass now:** `queue/weekly.sh` (or `queue/weekly.sh cheddar`).
- **Add an app:** follow the contract below, then add it to `apps.txt` and to
  `~/dev/renovate/config.js`.

## System design and architecture

### The rules (`app-ci.yml`)

Every app runs these jobs, in this shape:

| Job | Runs | Target |
| --- | --- | --- |
| config | always | reads `ci.env` |
| verify | always | `make verify` (lint, typecheck, tests, build) |
| audit | always | `make audit` |
| secret-scan | always | `make secret-scan` (gitleaks, whole history; ci.mk) |
| sast | always | `make sast` (Semgrep; ci.mk) |
| trivy | always | `make trivy` (dependencies via `trivy-fs`, each image via `trivy-image`) |
| smoke | `IMAGES=true` | `make smoke` |
| image | `IMAGES=true` | `make images`; on the default branch `make push` to GHCR |
| live | weekly pass, `DEPLOY=true` | `make live` if the app has it: checks against production |
| automerge | same-repo PR, all green | squash-merge, then start the default branch's run; never a PR that touches `.github/workflows/` |
| deploy | default branch, not a PR, not a rescan, all green, `DEPLOY=true`, `DEPLOY_ENABLED=true` | `make deploy` in the `production` environment |

Pull requests from forks never run (the stub's `if:`), so a public repository
never runs a stranger's code on the Mac.

### App contract

Each app has:

- `.github/workflows/ci.yml`: a copy of `templates/app-ci-stub.yml`, unchanged.
- `ci.env`: `IMAGES` and `DEPLOY` (`templates/ci.env`).
- `site.env`: `HOBBY` and `STATUS`, where it shows on the site (`templates/site.env`;
  Site listings below).
- A Makefile that starts with
  ```make
  APP := <repository name>
  PLATFORM ?= $(HOME)/dev/platform/repo
  include $(PLATFORM)/ci.mk
  ```
  and defines `verify`, `audit` and `trivy`, and with `IMAGES=true` also
  `images`, `smoke`, `push`, `clean` and (with `DEPLOY=true`) `deploy`. Images
  are named `$(RUN)-<name>:$(TAG)` locally and `$(IMAGE_PREFIX)/<name>:$(TAG)`
  when pushed. `deploy` applies the app's `k8s/` with `KUBECONFIG`, waits for
  the rollout and checks the live site; it reads secrets with
  `$(PLATFORM)/bin/secret NAME`. An optional `live` target checks production
  (deploy runs it after the rollout, and the weekly pass runs it on its own).
- Only production containers in `k8s/`: no CI, monitoring CronJobs or tools on the Pis.

`make ci` (from ci.mk) runs every check the workflow runs.

### The runner

One organization runner, `mac`, label `ci`, in `~/dev/platform/runner`: it
replaces the seven per-repository runners. It runs one job at a time, so jobs
from every app wait in one queue. `runner/job-started.sh` notes Docker's
containers and volumes; `runner/job-completed.sh` removes what the job added
(keeping `*-cache` volumes), prunes networks, dangling images and old build
cache, empties the job's checkout and resets the runner's Docker config to a
placeholder, so a job's GHCR sign-in never outlives it.

### The weekly pass

`queue/weekly.sh`, Fridays 11:00 (Mac local time). Renovate still runs
Mondays 05:17, so the pass checks the week's merged updates and security
patches at the end of the week. It first runs the site
listing sync (below). Then, for each app in `apps.txt`, in order, it starts
the app's CI on its default branch with `rescan=true` (every check, no deploy) and waits for it before the next. Apps
not yet on the shared CI are skipped. A failure shows a macOS notification and
is logged in `~/dev/platform/artifacts/weekly.log`.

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
