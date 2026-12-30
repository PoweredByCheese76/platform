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
# $(call trivy-image,...)), with IMAGES=true images, smoke, push, clean
# and deploy, and with INTEGRATION=true or solo integration (README.md,
# "App contract"). Plain GNU Make 3.81 (macOS's own).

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
# apps, never share one. Each runner has its own checkout folder, so jobs
# running at once on different runners never share a name either, and the
# runner's cleanup (runner/cleanup.sh) removes what carries this job's $(RUN).
RUN := $(APP)-$(shell printf '%s' "$(CURDIR)" | shasum | cut -c1-8)
TMP := .ci

# Which runner a container belongs to, so its cleanup removes only its own
# (runner/install.sh sets CI_RUNNER; GitHub sets RUNNER_NAME). Put
# $(CI_LABEL) on any `docker run` or `docker create` that isn't named $(RUN)-…
CI_RUNNER ?= $(RUNNER_NAME)
CI_LABEL := $(if $(CI_RUNNER),--label io.poweredbycheese.runner=$(CI_RUNNER))
# One trivy database per runner: two trivy runs can't share a cache at once.
TRIVY_CACHE := trivy$(if $(CI_RUNNER),-$(CI_RUNNER))-cache

ifeq ($(CI),true)
# A compose project per checkout, not per folder name: two runners checking
# out the same app would otherwise share containers named <folder>-web-1.
# Compose names must be lowercase.
ifndef COMPOSE_PROJECT_NAME
export COMPOSE_PROJECT_NAME := $(shell printf '%s' '$(RUN)' | tr '[:upper:]' '[:lower:]')
endif
endif
# CI sets it from the repository (the setup action); GHCR names are lowercase.
IMAGE_PREFIX ?= ghcr.io/poweredbycheese76/$(shell printf '%s' '$(APP)' | tr '[:upper:]' '[:lower:]')
# Before a `docker build` or `docker pull`: tries again when a registry answers
# "too many requests", and only then (bin/retry-pull).
RETRY_PULL := $(PLATFORM)/bin/retry-pull
TRIVY_FS_FLAGS ?= --skip-dirs /src/node_modules --skip-dirs /src/.ci
# Extra flags for each image scan, e.g. --ignore-unfixed.
TRIVY_IMAGE_FLAGS ?=

.PHONY: ci secret-scan sast trivy-fs

ci: verify audit secret-scan sast trivy
ifeq ($(IMAGES),true)
ci: smoke
endif
ifneq ($(filter true solo,$(INTEGRATION)),)
ci: integration
endif

# The whole history, so a secret committed and later removed still fails.
# In a worktree, .git is a file naming the main clone's git directory by its
# absolute path; mounting that directory at the same path lets gitleaks read
# the history (without it, gitleaks scans 0 commits and passes).
GIT_COMMON := $(shell git rev-parse --path-format=absolute --git-common-dir)
secret-scan:
	docker run --rm $(CI_LABEL) -v "$(CURDIR):/repo:ro" -v "$(GIT_COMMON):$(GIT_COMMON):ro" $(GITLEAKS) git --redact --no-banner /repo

# The source, not what a build made: a local `make ci` builds before this runs,
# and CI's sast job never has a build, so both scan the same files.
SEMGREP_EXCLUDE ?= .output .nuxt .nitro .data dist build .ci
sast:
	docker run --rm $(CI_LABEL) -v "$(CURDIR):/src" -w /src $(SEMGREP) semgrep scan --config auto --error $(addprefix --exclude ,$(SEMGREP_EXCLUDE)) .

# Each scan also leaves its findings as JSON in $(CVE_DIR), those a
# .trivyignore skips included, for the admin's Vulnerabilities page
# (cve/report.mjs, which app-ci.yml runs on main). That second pass reuses the
# database the scan just fetched and never changes the scan's own result.
CVE_DIR := $(TMP)/cve
CVE_JSON := --severity CRITICAL,HIGH --skip-db-update --show-suppressed --quiet --exit-code 0 --format json

# Dependencies and config. The vulnerability database stays in a volume
# between runs (the runner's cleanup keeps *-cache volumes), one per runner.
trivy-fs:
	mkdir -p $(CVE_DIR)
	docker run --rm $(CI_LABEL) -v $(TRIVY_CACHE):/root/.cache -v "$(CURDIR):/src:ro" $(TRIVY) fs $(TRIVY_FS_FLAGS) --severity CRITICAL,HIGH --exit-code 1 /src; \
	  status=$$?; \
	  docker run --rm $(CI_LABEL) -v $(TRIVY_CACHE):/root/.cache -v "$(CURDIR):/src:ro" -v "$(CURDIR)/$(CVE_DIR):/out" $(TRIVY) fs $(TRIVY_FS_FLAGS) $(CVE_JSON) --output /out/fs.json /src \
	    || { rm -f $(CVE_DIR)/fs.json; echo "trivy-fs: no JSON report for the admin (the scan's result above stands)"; }; \
	  exit $$status

# $(call trivy-image,IMAGE:TAG): one built image, saved to a file so trivy
# needs no Docker socket. Its JSON is $(CVE_DIR)/image-<name>.json, the name
# being the image's without $(RUN)- and the tag ($(RUN)-web:TAG: image-web.json).
cve-image-name = $(subst /,_,$(firstword $(subst :, ,$(patsubst $(RUN)-%,%,$(1)))))
define trivy-image
mkdir -p $(TMP) $(CVE_DIR)
docker save -o $(TMP)/scan.tar $(1)
docker run --rm $(CI_LABEL) -v $(TRIVY_CACHE):/root/.cache -v "$(CURDIR)/$(TMP):/in:ro" $(TRIVY) image $(TRIVY_IMAGE_FLAGS) --severity CRITICAL,HIGH --exit-code 1 --input /in/scan.tar; \
  status=$$?; \
  docker run --rm $(CI_LABEL) -v $(TRIVY_CACHE):/root/.cache -v "$(CURDIR)/$(TMP):/in:ro" -v "$(CURDIR)/$(CVE_DIR):/out" $(TRIVY) image $(TRIVY_IMAGE_FLAGS) $(CVE_JSON) --output /out/image-$(call cve-image-name,$(1)).json --input /in/scan.tar \
    || { rm -f $(CVE_DIR)/image-$(call cve-image-name,$(1)).json; echo "trivy-image: no JSON report for the admin (the scan's result above stands)"; }; \
  rm -f $(TMP)/scan.tar; exit $$status
endef
