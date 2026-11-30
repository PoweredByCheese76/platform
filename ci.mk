# Shared CI rules for every app, included by the app's Makefile:
#
#   APP := homepage            # the GitHub repository's name
#   PLATFORM ?= $(HOME)/dev/platform/repo
#   include $(PLATFORM)/ci.mk
#
# In CI, PLATFORM is set by the setup action to the platform version the
# workflow runs; on the Mac it's the local checkout. It gives every app the
# same `ci` target, the same pinned scanners and the same secret-scan, sast and
# dependency-CVE rules. The app adds verify, audit, trivy (calling trivy-fs and
# $(call trivy-image,...)), and with IMAGES=true images, smoke, push, clean
# and deploy (README.md, "App contract"). Plain GNU Make 3.81 (macOS's own).

SEMGREP  := semgrep/semgrep@sha256:67319956da3dcb58baf5b322899c15458e3963e7018a86aeeb5cd224e69cb77a
TRIVY    := aquasec/trivy:0.76.1@sha256:790fd66d1697395d8693d1acaa1ea702406a20f109b6fc7bac8db623eca6c06c
GITLEAKS := zricethezav/gitleaks:v8.30.1@sha256:c00b6bd0aeb3071cbcb79009cb16a60dd9e0a7c60e2be9ab65d25e6bc8abbb7f

ifndef APP
$(error set APP := <repository name> before including ci.mk)
endif

# IMAGES and DEPLOY: what the shared workflow runs for this app.
include $(CURDIR)/ci.env

# On the runner (a launchd service), Docker's keychain helper can't open the
# keychain, so every pull fails: Docker gets a config with no helper, unless a
# job set DOCKER_CONFIG itself. DOCKER_HOST keeps Docker Desktop's engine.
ifeq ($(CI),true)
export DOCKER_HOST := $(shell docker context inspect --format '{{.Endpoints.docker.Host}}')
ifndef DOCKER_CONFIG
export DOCKER_CONFIG := $(CURDIR)/.ci/docker
$(shell $(PLATFORM)/bin/docker-config.sh "$(DOCKER_CONFIG)")
endif
endif

TAG ?= local
# Container and image names unique to this checkout, so two checkouts, or two
# apps, never share one.
RUN := $(APP)-$(shell printf '%s' "$(CURDIR)" | shasum | cut -c1-8)
TMP := .ci
# CI sets it from the repository (the setup action); GHCR names are lowercase.
IMAGE_PREFIX ?= ghcr.io/poweredbycheese76/$(shell printf '%s' '$(APP)' | tr '[:upper:]' '[:lower:]')
TRIVY_FS_FLAGS ?= --skip-dirs /src/node_modules --skip-dirs /src/.ci

.PHONY: ci secret-scan sast trivy-fs

ifeq ($(IMAGES),true)
ci: verify audit secret-scan sast trivy smoke
else
ci: verify audit secret-scan sast trivy
endif

# The whole history, so a secret committed and later removed still fails.
secret-scan:
	docker run --rm -v "$(CURDIR):/repo:ro" $(GITLEAKS) git --redact --no-banner /repo

# The source, not what a build made: a local `make ci` builds before this runs,
# and CI's sast job never has a build, so both scan the same files.
SEMGREP_EXCLUDE ?= .output .nuxt .nitro .data dist build .ci
sast:
	docker run --rm -v "$(CURDIR):/src" -w /src $(SEMGREP) semgrep scan --config auto --error $(addprefix --exclude ,$(SEMGREP_EXCLUDE)) .

# Dependencies and config. The vulnerability database stays in a volume
# between runs (the runner's cleanup keeps *-cache volumes).
trivy-fs:
	docker run --rm -v trivy-cache:/root/.cache -v "$(CURDIR):/src:ro" $(TRIVY) fs $(TRIVY_FS_FLAGS) --severity CRITICAL,HIGH --exit-code 1 /src

# $(call trivy-image,IMAGE:TAG): one built image, saved to a file so trivy
# needs no Docker socket.
define trivy-image
mkdir -p $(TMP)
docker save -o $(TMP)/scan.tar $(1)
docker run --rm -v trivy-cache:/root/.cache -v "$(CURDIR)/$(TMP):/in:ro" $(TRIVY) image --severity CRITICAL,HIGH --exit-code 1 --input /in/scan.tar; \
  status=$$?; rm -f $(TMP)/scan.tar; exit $$status
endef
