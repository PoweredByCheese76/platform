#!/usr/bin/env bash
# bin/check-secrets against a fake curl: which answers fail a deploy, which
# only warn, and that no value reaches curl's arguments. No network.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/curl" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
cat > /dev/null
for a in "$@"; do case "$a" in https://*) url=$a ;; esac; done
case "$url" in
  *mailjet*) printf '%s' "${MAILJET_CODE:-200}" ;;
  *ghcr.io*) printf '%s' "${GHCR_CODE:-200}" ;;
  *) printf '%s' 200 ;;
esac
FAKE
chmod +x "$tmp/curl"
export PATH="$tmp:$PATH" FAKE_LOG="$tmp/log" GITHUB_REPOSITORY=PoweredByCheese76/Homefile
tunnel=$(printf '{"a":"x","t":"y","s":"z"}' | base64 | tr -d '\n')
run() { DEPLOY_SECRETS=$1 "$here/check-secrets" > "$tmp/out" 2>&1; }
pass=0
expect() { # want-exit description secrets
  if run "$3"; then got=0; else got=1; fi
  if [ "$got" = "$1" ]; then pass=$((pass + 1)); else echo "FAIL: $2 (exit $got)"; cat "$tmp/out"; exit 1; fi
}
expect 0 "nothing set" '{}'
expect 0 "good Mailjet and GHCR" '{"MAILJET_API_KEY":"k1","MAILJET_SECRET_KEY":"s1","GHCR_PULL_TOKEN":"g1"}'
MAILJET_CODE=401 expect 1 "Mailjet refuses" '{"MAILJET_API_KEY":"k1","MAILJET_SECRET_KEY":"s1"}'
MAILJET_CODE=000 expect 0 "Mailjet unreachable only warns" '{"MAILJET_API_KEY":"k1","MAILJET_SECRET_KEY":"s1"}'
GHCR_CODE=403 expect 1 "GHCR refuses" '{"GHCR_PULL_TOKEN":"g1"}'
expect 1 "half a Mailjet pair" '{"MAILJET_API_KEY":"k1"}'
expect 0 "a tunnel token" "{\"CLOUDFLARE_TUNNEL_TOKEN\":\"$tunnel\"}"
expect 1 "not a tunnel token" '{"CLOUDFLARE_TUNNEL_TOKEN":"nope"}'
expect 1 "short VAPID key" '{"VAPID_PRIVATE_KEY":"abc"}'
expect 1 "Kanidm id without secret" '{"KANIDM_CLIENT_ID":"homefile"}'
grep -q 'repository:poweredbycheese76/homefile:pull' "$FAKE_LOG" || { echo "FAIL: GHCR package not lowercased"; exit 1; }
if grep -qE 'k1|s1|g1' "$FAKE_LOG"; then echo "FAIL: a secret reached curl's arguments"; exit 1; fi
echo "check-secrets: $pass cases pass"
