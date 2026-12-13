#!/usr/bin/env bash
# Does this run change anything but documentation? app-ci.yml's config job
# runs it and writes `code=true` or `code=false` to $GITHUB_OUTPUT. With
# code=false the run skips the image build (and its smoke test and CVE scan),
# the integration tests and the deploy: a README fix doesn't rebuild and
# redeploy the app. verify and the security checks still run.
#
# What counts as documentation: the app's ci.env `DOCS` (an extended regex on
# the repository path), by default Markdown at the root and anything in docs/.
# The homepage's content is Markdown, so the default never matches it.
#
# The changes, by event:
#   pull_request  the PR's own changes (the merge commit against its base)
#   push, workflow_dispatch on the default branch
#                 everything since the commit last deployed to production,
#                 so a code change merged earlier whose run never deployed
#                 (cancelled, failed) is never skipped by a docs change on top
#   anything else, or a rescan: code=true
#
# Needs: EVENT, SHA, REPO, DEFAULT_BRANCH, REF, RESCAN, GH_TOKEN (contents and
# actions: read), and a checkout with at least 2 commits of history.
set -euo pipefail

out=${GITHUB_OUTPUT:-/dev/stdout}
docs=$(sed -n 's/^DOCS=//p' ci.env 2>/dev/null || true)
docs=${docs:-'^[^/]+\.md$|^docs/'}

say() {
  echo "code=$1" >> "$out"
  echo "Code changed: $1 ($2)" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
  exit 0
}

[ "${RESCAN:-false}" = true ] && say true "weekly rescan"

case "$EVENT" in
  pull_request)
    files=$(git diff --name-only HEAD^1 HEAD) || say true "no diff against the base"
    ;;
  push|workflow_dispatch)
    [ "$REF" = "refs/heads/$DEFAULT_BRANCH" ] || say true "not the default branch"
    # The commit of the newest run whose deploy job succeeded (the Actions
    # API: the stub grants no deployments permission).
    deployed=""
    for run in $(gh api "repos/$REPO/actions/runs?branch=$DEFAULT_BRANCH&status=completed&per_page=30" \
        --jq '.workflow_runs[] | select(.path == ".github/workflows/ci.yml") | "\(.id):\(.head_sha)"' 2>/dev/null || true); do
      if [ -n "$(gh api "repos/$REPO/actions/runs/${run%%:*}/jobs?per_page=50" \
          --jq '.jobs[] | select((.name | endswith("Deploy to the Raspberry Pi cluster")) and .conclusion == "success") | .id' 2>/dev/null)" ]; then
        deployed=${run#*:}
        break
      fi
    done
    [ -n "$deployed" ] || say true "no successful deploy in the last 30 runs"
    [ "$deployed" = "$SHA" ] && say true "this commit is already deployed; deploying it again"
    # compare lists at most 300 files: more than that is never docs-only.
    files=$(gh api "repos/$REPO/compare/$deployed...$SHA" --jq 'if (.files | length) >= 300 then "-" else .files[].filename end' 2>/dev/null) ||
      say true "could not compare with ${deployed:0:7}"
    ;;
  *) say true "$EVENT" ;;
esac

[ -n "$files" ] || say true "no files changed"
if grep -qvE "$docs" <<<"$files"; then
  say true "$(grep -cvE "$docs" <<<"$files" | tr -d ' ') non-documentation file(s)"
fi
say false "only documentation changed"
