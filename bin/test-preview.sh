#!/usr/bin/env bash
# Tests bin/preview offline (make test), with fake docker, tailscale, gh and
# curl: which previews a sweep removes, which serve entries it leaves alone,
# an app without a preview target, and the cap on previews at once.
set -euo pipefail
preview=$(cd "$(dirname "$0")" && pwd)/preview
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/app" "$T/none"
# shellcheck disable=SC2016 # $(...) is Make's
printf 'preview:\n\t@$(PREVIEW_RUN) --name $(PREVIEW)-web -p 127.0.0.1:$(PREVIEW_PORT):8080 img >/dev/null\n' > "$T/app/Makefile"
printf 'verify:\n' > "$T/none/Makefile"

# containers: "id app/pr port created"; serve: one port a line; foreign: not ours.
cat > "$T/bin/docker" <<'SH'
#!/usr/bin/env bash
echo "docker $*" >> "$T/log"
arg() { local w=$1 a; shift; for a in "$@"; do case "$a" in "$w"*) echo "${a#"$w"}"; return ;; esac; done; }
case "$1" in
  ps)
    want=$(arg label=io.poweredbycheese.preview= "$@"); pub=$(arg publish= "$@")
    while read -r id p port made; do
      [ -z "$want" ] || [ "$p" = "$want" ] || continue
      [ -z "$pub" ] || [ "$port" = "$pub" ] || continue
      case "$*" in *CreatedAt*) echo "$made" ;; *'{{.Label'*) echo "$p" ;; *) echo "$id" ;; esac
    done < "$T/containers" ;;
  inspect) case "$*" in *PortBindings*) awk -v i="${*: -1}" '$1 == i { print $3 }' "$T/containers" ;; *) exit 1 ;; esac ;;
  rm) id=${*: -1}; grep -v "^$id " "$T/containers" > "$T/tmp" || true; mv "$T/tmp" "$T/containers" ;;
  run)
    p=$(arg io.poweredbycheese.preview= "$@"); port=$(arg 127.0.0.1: "$@"); port=${port%:*}
    echo "new$port $p $port 2026-12-31" >> "$T/containers" ;;
esac
SH
cat > "$T/bin/tailscale" <<'SH'
#!/usr/bin/env bash
case "$1 $2" in
  "status --json") echo '{"CertDomains":["mac.example.ts.net"]}' ;;
  "serve status") sort -u "$T/serve" | jq -Rn '{Web: (reduce inputs as $l ({}; ($l | split(" ")) as $f
      | .["mac.example.ts.net:" + $f[0]] = {Handlers: {"/": {Proxy: $f[1]}}}))}' ;;
  "serve --bg") p=${3#--https=}; echo "$p $4" >> "$T/serve" ;;
  "serve --https="*) p=${2#--https=}; grep -v "^$p " "$T/serve" > "$T/tmp" || true; mv "$T/tmp" "$T/serve" ;;
esac
SH
cat > "$T/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "gh $*" >> "$T/log"
[ "$1 $2" = "pr view" ] || exit 0
s=$(grep "^$5 $3 " "$T/prs" | cut -d' ' -f3); [ -n "$s" ] || exit 1; echo "$s"
SH
printf '#!/bin/sh\necho 200\n' > "$T/bin/curl"
chmod +x "$T/bin/"*
export T PATH=$T/bin:$PATH TAILSCALE=$T/bin/tailscale CI_STATE_DIR=$T/state TAG=0123456789 PREVIEW_MAX=3
# bin/preview appends to PATH, so the fakes stay first.
fail() { echo "FAIL: $*"; cat "$T/containers" "$T/serve"; exit 1; }
has() { grep -q "$2" "$T/$1" || fail "$1 lacks $2"; }
hasnt() { if grep -q "$2" "$T/$1"; then fail "$1 still has $2"; fi; }
on() { echo "$1 http://127.0.0.1:${2:-$1}"; }

echo "1. A sweep removes merged and closed PRs' previews, and only those"
cat > "$T/containers" <<X
a gather/17 37017 2026-12-01
b gather/1 37001 2026-12-02
c admin/5 41005 2026-12-03
d woodworking/8 40008 2026-12-04
X
{ on 37017; on 37001; on 41005; on 40008; on 45555; on 443 8080; on 12345 9999; } > "$T/serve"
printf 'PoweredByCheese76/gather 17 MERGED\nPoweredByCheese76/gather 1 OPEN\nPoweredByCheese76/admin 5 CLOSED\n' > "$T/prs"
"$preview" sweep >/dev/null
hasnt containers gather/17; hasnt serve '^37017 '; hasnt containers admin/5; hasnt serve '^41005 '
has containers gather/1; has serve '^37001 '
echo "2. GitHub not answering leaves a preview alone"
has containers woodworking/8; has serve '^40008 '
echo "3. An address with no containers goes; one that isn't a preview's stays"
hasnt serve '^45555 '; has serve '^443 '; has serve '^12345 '

echo "4. No preview target: nothing happens"
out=$(cd "$T/none" && "$preview" up gather 3)
[ "$out" = "gather has no preview target" ] || fail "ran without a target"
hasnt containers gather/3

echo "5. A new preview is served and commented on; the oldest makes room (3 at most)"
echo "e cheddar/2 32002 2026-11-01" >> "$T/containers"
(cd "$T/app" && "$preview" up gather 4) >/dev/null
has containers 'gather/4 37004'; has serve '^37004 '; has log 'issues/4/comments -f body=.*pbc-preview'
hasnt containers cheddar/2; has containers gather/1; has containers woodworking/8
grep -q 'docker run .*io.poweredbycheese.runner' "$T/log" && fail "a preview carries a runner's label"

echo "6. Bad names are refused"
for bad in "gather 0" "gather x" "gather -1" "nosuch 4" "../x 4"; do
  # shellcheck disable=SC2086 # two arguments
  if "$preview" down $bad 2>/dev/null; then fail "accepted '$bad'"; fi
done
[ ! -e "$T/state/preview.lock" ] || fail "left the lock"
echo "preview: all passed"
