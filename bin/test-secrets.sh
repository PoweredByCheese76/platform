#!/usr/bin/env bash
# bin/secrets against a fake gh that keeps its "GitHub" in a folder: what a
# push sends, what it leaves alone, and that no value is ever shown or put on
# a command line. Needs age.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
export SECRETS_DIR=$d/secrets GITHUB_FAKE=$d/github
mkdir -p "$SECRETS_DIR" "$GITHUB_FAKE" "$d/bin"
cat > "$d/bin/gh" <<'GH'
#!/usr/bin/env bash
# gh secret list|set [NAME] -R ORG/REPO [-e ENV] [--json …]
set -euo pipefail
echo "$*" >> "$GITHUB_FAKE.argv"
verb=$2; shift 2; name= env=repo
[ "$verb" = set ] && { name=$1; shift; }
while [ $# -gt 0 ]; do case "$1" in -R) repo=${2#*/} ;; -e) env=$2 ;; esac; shift 2; done
at=$GITHUB_FAKE/$repo/$env; mkdir -p "$at"
if [ "$verb" = set ]; then cat > "$at/$name"; n=$(cat "$GITHUB_FAKE.n" 2>/dev/null || echo 0); echo $((n + 1)) > "$GITHUB_FAKE.n"; echo "t$n" > "$at/.$name"; exit; fi
first=1; printf '['
for f in "$at"/*; do [ -e "$f" ] || continue; [ "$first" ] || printf ,; first=; printf '{"name":"%s","updatedAt":"%s"}' "${f##*/}" "$(cat "$at/.${f##*/}")"; done
printf ']'
GH
chmod +x "$d/bin/gh"; export PATH=$d/bin:$PATH
set_outside() { printf %s "$3" | gh secret set "$2" -R "x/$1" -e production; }
all=$d/output
secrets() { "$here/secrets" "$@" 2>&1 | tee -a "$all"; }
want() { grep -qE -- "$2" <<<"$1" || { echo "FAIL: wanted /$2/ in:"; echo "$1"; exit 1; }; }

printf 'API_KEY=hush-mail\nOTHER=x\n' > "$d/mail.txt"
printf 'hush-tunnel\n' > "$d/tunnel.txt"
cat > "$SECRETS_DIR/map.json" <<JSON
{"secrets": {
  "mail": {"file": "$d/mail.txt", "key": "API_KEY", "to": ["one/production/MAIL", "two/production/MAIL"]},
  "tunnel": {"file": "$d/tunnel.txt", "to": ["one/production/TUNNEL"]},
  "typed": {"to": ["one/repo/TYPED"]},
  "gone": {"file": "$d/nowhere.txt", "to": []}},
 "elsewhere": {"KUBE_CONFIG": "scripts/setup-deploy.sh"}}
JSON
set_outside one TUNNEL other; set_outside one KUBE_CONFIG k; set_outside one MYSTERY m

out=$(secrets import)
want "$out" 'mail +added'; want "$out" 'typed +no file'; want "$out" 'gone +MISSING'
out=$(secrets diff)
want "$out" 'one/production/MAIL +NEW'; want "$out" 'two/production/MAIL +NEW'
want "$out" 'one/production/TUNNEL +unproven'; want "$out" 'one/repo/TYPED +no value'
want "$out" '^2 to push, 1 unproven, 6 in all'
out=$(secrets diff one)
want "$out" 'one/production/KUBE_CONFIG +not from here: scripts/setup-deploy.sh'; want "$out" 'MYSTERY +not from here: nobody'
[ ! -e "$GITHUB_FAKE/two/production/MAIL" ] || { echo 'FAIL: diff pushed'; exit 1; }

out=$(echo no | secrets push || true); want "$out" 'nothing pushed'
[ ! -e "$GITHUB_FAKE/two/production/MAIL" ] || { echo 'FAIL: pushed without a yes'; exit 1; }
out=$(echo yes | secrets push); want "$out" 'pushed two/production/MAIL'
[ "$(cat "$GITHUB_FAKE/one/production/MAIL")" = hush-mail ]
[ "$(cat "$GITHUB_FAKE/one/production/TUNNEL")" = other ] || { echo 'FAIL: a plain push replaced an unproven secret'; exit 1; }
echo yes | secrets push one/production/TUNNEL >/dev/null
[ "$(cat "$GITHUB_FAKE/one/production/TUNNEL")" = hush-tunnel ]
want "$(secrets push)" 'Nothing to push'

# Rotated here, then changed behind our back.
printf 'API_KEY=hush-mail2\n' > "$d/mail.txt"
want "$(secrets import)" 'mail +CHANGED'
set_outside two MAIL by-hand
out=$(secrets); want "$out" 'one/production/MAIL +CHANGED here'; want "$out" 'two/production/MAIL +unproven: changed on GitHub'
printf 'hush-typed\n' | secrets set typed
[ "$("$here/secrets" get typed)" = hush-typed ]
want "$(secrets diff one)" 'one/repo/TYPED +NEW'

if grep -rq hush "$all" "$GITHUB_FAKE.argv" "$SECRETS_DIR"; then echo 'FAIL: a value was shown, on a command line, or stored in the clear'; exit 1; fi
[ -z "$(find "$SECRETS_DIR" -name 'store.*' -perm +077)" ] || { echo 'FAIL: the store is readable by others'; exit 1; }
echo "secrets: all tests passed"
