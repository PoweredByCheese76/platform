#!/usr/bin/env bash
# Tests for bin/ci-changes.sh against a scratch repository and a fake gh: no
# network. Run by `make test`.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
git init -q
commit() { git add -A && git -c user.email=t@t -c user.name=t commit -qm "$1"; }
printf 'IMAGES=true\nDEPLOY=true\n' > ci.env
echo a > app.js
commit base

fail=0
check() { # check NAME WANT [ENV...]
  local name=$1 want=$2 got
  shift 2
  got=$(env GITHUB_OUTPUT=/dev/stdout GITHUB_STEP_SUMMARY=/dev/null "$@" "$here/ci-changes.sh" | sed -n 's/^code=//p')
  if [ "$got" = "$want" ]; then echo "ok   $name"; else echo "FAIL $name: want $want, got $got"; fail=1; fi
}

mkdir docs && echo x > README.md && echo y > docs/guide.txt
commit docs
check "PR: root Markdown and docs/" false EVENT=pull_request
check "rescan always checks" true EVENT=pull_request RESCAN=true

mkdir -p content && echo z > content/page.md
commit content
check "PR: Markdown outside the root is code" true EVENT=pull_request

echo 'DOCS=\.md$' >> ci.env
commit docs-rule
check "PR: ci.env DOCS (ci.env itself changed)" true EVENT=pull_request
echo b > NOTES.md && echo c > content/other.md
commit md
check "PR: ci.env DOCS" false EVENT=pull_request

check "push to another branch" true EVENT=push REF=refs/heads/x DEFAULT_BRANCH=main
check "schedule" true EVENT=schedule

# Default branch: compared with the last successful production deployment
# (ci.env now says DOCS=\.md$).
mkdir bin
cat > bin/gh <<'GH'
#!/usr/bin/env bash
case "$*" in
  *"deployments?"*) printf '%s\n' 2 1 ;;
  *deployments/2/statuses*) echo failure ;;
  *deployments/1/statuses*) echo success ;;
  *deployments/1*) echo deployedsha ;;
  *compare/deployedsha...*) printf '%s\n' $FILES ;;
  *) exit 1 ;;
esac
GH
chmod +x bin/gh
main=(EVENT=workflow_dispatch REF=refs/heads/main DEFAULT_BRANCH=main REPO=o/r SHA=newsha PATH="$tmp/bin:$PATH")
check "main: only docs since the deploy" false "${main[@]}" FILES="README.md content/x.md"
check "main: code since the deploy" true "${main[@]}" FILES="README.md app.js"
check "main: the deployed commit again" true "${main[@]}" SHA=deployedsha FILES=README.md
exit $fail
