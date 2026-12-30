# The platform's own CI, through its own ci.mk (the same rules as every app):
# `make ci`. Needs Docker and shellcheck.
APP := platform
# Always this checkout's ci.mk, so a change to it is tested by its own PR.
PLATFORM := $(CURDIR)
include $(PLATFORM)/ci.mk

ACTIONLINT := rhysd/actionlint:1.7.12@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667

.PHONY: verify audit trivy actionlint shellcheck plists test

verify: actionlint shellcheck plists test

actionlint:
	docker run --rm -v "$(CURDIR):/repo:ro" -w /repo $(ACTIONLINT) -color

shellcheck:
	shellcheck $(filter-out bin/secrets,$(wildcard bin/*)) live/signed-in runner/*.sh queue/*.sh

plists:
	plutil -lint queue/*.plist watch/*.plist

# queue/site-sync.sh against a scratch homepage and a fake gh, and the
# runners' Docker cleanup against a fake docker, bin/check-secrets against a
# fake curl, bin/retry-pull against a fake build, bin/secrets against a fake gh,
# the decisions of the watcher and the signed-in check, and the CVE report's reading of Trivy's JSON. Only npm uses the network.
test:
	bash queue/test-site-sync.sh
	bash runner/test-cleanup.sh
	bash bin/test-check-secrets.sh
	bash bin/test-secrets.sh
	bash bin/test-retry-pull.sh
	bash bin/test-ci-changes.sh
	bash bin/test-preview.sh
	node --test watch/watch.test.mjs cve/report.test.mjs
	cd live && npm ci --silent --no-audit --no-fund && node --test

# The signed-in check's one package; the pinned images are covered by trivy-fs.
audit:
	cd live && npm audit

trivy: trivy-fs
