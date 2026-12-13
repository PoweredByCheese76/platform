# Adding an app

`bin/new-app <name> "<Title>"` does the first block in one go; the rest is
the app's own work or needs the mini. Each line says why it exists, so nothing
gets skipped as optional. (`DRY_RUN=1` shows what it would do.)

## Done by `bin/new-app`
- Private repository `PoweredByCheese76/<name>`, branches deleted on merge.
- `.github/workflows/ci.yml` (the stub), `ci.env`, `site.env`, `renovate.json5`, a `Makefile` and `CLAUDE.md` from `templates/`; the shared rules added by `queue/rules-sync.sh`.
- Repository variable `DEPLOY_ENABLED=false`: nothing deploys until the app is ready.
- A PR adding it to `apps.txt` (the weekly pass) and a PR adding its Kanidm client to cheese-id (`clients-kanidm/<name>.json`, open to every Cheese ID; change the group if only some people may use it, and ask G first).

## The app
- Makefile targets per README "App contract": `$(RUN)-` names or `$(CI_LABEL)`, no fixed host ports.
- `k8s/`: only production containers; a nightly NAS backup CronJob for any data, newest 3 kept (copy woodworking's `k8s/app/backup-nas.yaml` and `k8s/cluster/backup-nas.yaml`); probes `/healthz` and `/readyz`.
- Rind pinned to an exact tag; Sign in with Cheese ID as the only sign-in; Rind's `CheeseTopBar`.
- README and CLAUDE.md filled in.

## Secrets (from the secrets store on the mini, `bin/secrets` (README, "The secrets store"); never a local .env)
- Repository: `GHCR_PULL_TOKEN` (pods pull images after the deploy job's token dies).
- `production` environment: `KUBE_CONFIG` (the deployer for the app's namespace), `CLOUDFLARE_TUNNEL_TOKEN` if it has its own tunnel, the app's own keys. `KANIDM_CLIENT_SECRET` arrives when the clients are applied.
- The deploy tries each with `bin/check-secrets` before changing anything.

## On the mini (one self-deleting script if G must run it)
- `k8s/cluster/` applied with the admin kubeconfig (namespace, deployer Role, NAS volume).
- Cheese ID: the logo `clients/logos/<name>.svg`, then `make kanidm-clients` in cheese-id.
- `~/dev/renovate/config.js`: add the repository.

## Cloudflare
- The tunnel's public hostname `<name>.poweredbycheese.com`.
- Add the host to the "Country block" rule's host list.

## Homepage and family
- `content/<hobby>/<name>.md` with `app: <name>`, its images and share card (homepage CLAUDE.md).
- `CENTER_APPS` (app/utils/center.ts) and `content/help/<name>.yml`; a status line in `stats/status.mjs` `CHECKS`.
- Rind's `FAMILY` list and icons (`node scripts/make-icons.mjs`), released by changing Rind's `VERSION`.
- Admin's `APPS` if it gets a console.

## Then
- Set `DEPLOY_ENABLED=true`; the first green main run deploys. Check it live, signed in, on an iPhone-sized Safari tab.
