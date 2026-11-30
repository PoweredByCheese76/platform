#!/usr/bin/env bash
# Writes a Docker config for CI into DIR: the Mac's usual config
# (~/.docker/config.json) without its credential helpers, which a launchd
# service can't use (the keychain is closed to it), and without its sign-ins.
# cliPluginsExtraDirs stays, so `docker build` still finds Docker Desktop's
# buildx. One empty ghcr.io entry stops Docker looking for the keychain helper
# on its own; public pulls stay anonymous.
#
#   bin/docker-config.sh DIR
set -euo pipefail
dir=${1:?usage: docker-config.sh DIR}
src=$HOME/.docker/config.json
[ -f "$src" ] || src=/dev/null
mkdir -p "$dir"
python3 -I - "$src" "$dir/config.json" "$HOME" <<'PY'
import json, sys
src, dst, home = sys.argv[1:]
try:
    config = json.load(open(src))
except ValueError:
    config = {}
config.pop('credsStore', None)
config.pop('credHelpers', None)
config['auths'] = {'ghcr.io': {}}
dirs = config.get('cliPluginsExtraDirs', []) + [
    home + '/.docker/cli-plugins',
    '/Applications/Docker.app/Contents/Resources/cli-plugins',
]
config['cliPluginsExtraDirs'] = list(dict.fromkeys(dirs))
with open(dst, 'w') as f:
    json.dump(config, f, indent=2)
    f.write('\n')
PY
