# __TITLE__

__APP__.poweredbycheese.com. Usage, secrets, architecture: README.md.
~/dev/CLAUDE.md applies too.

## Stack
Nuxt 4 + Rind (an exact tag) · Sign in with Cheese ID (Kanidm) · home k3s Pi cluster, namespace `__APP__`, public through a Cloudflare Tunnel · shared CI (PoweredByCheese76/platform).

## Commands
- `make ci` runs every check; `make live` checks production.

## Workflow
- Branch, PR, CI on the mini's runners; a green PR merges itself and `main` deploys once the repository variable `DEPLOY_ENABLED` is `true`.

## Gotchas
- Keep `IMAGE_PREFIX` lowercase (ghcr.io/poweredbycheese76/__APP__): GHCR rejects capitals.
