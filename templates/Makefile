# __APP__'s build, tests and deploy, on the shared CI rules
# (PoweredByCheese76/platform: ci.mk and app-ci.yml). `make ci` runs every
# check the workflow runs. Fill in each target; the contract is platform's
# README ("App contract"). Plain GNU Make 3.81 (macOS).

APP := __APP__
PLATFORM ?= $(HOME)/dev/platform/repo
include $(PLATFORM)/ci.mk

# Production: must match the tunnel's public hostname.
HOST := __APP__.poweredbycheese.com

.PHONY: verify audit trivy images smoke push clean deploy live

# Lint, typecheck, tests and build.
verify:
	@echo "TODO: lint, typecheck, test, build"; exit 1

audit:
	@echo "TODO: pnpm audit --audit-level high"; exit 1

trivy: trivy-fs

# IMAGES=true: arm64 images named $(RUN)-<name>:$(TAG) locally, pushed as
# $(IMAGE_PREFIX)/<name>:$(TAG). Containers and volumes are named $(RUN)-...
# or carry $(CI_LABEL); no fixed names or host ports (publish 127.0.0.1::PORT
# and read it with `docker port`).
images:
	@echo "TODO"; exit 1
smoke:
	@echo "TODO"; exit 1
push:
	@echo "TODO"; exit 1
clean:
	@echo "TODO: remove this run's $(RUN)- images"; exit 1

# DEPLOY=true: apply k8s/ with KUBECONFIG, wait for the rollout, check the
# live site. Secrets come from $(PLATFORM)/bin/secret NAME, after
# bin/check-secrets has tried them.
deploy:
	@echo "TODO"; exit 1

# Checks against production (after each deploy and in the weekly pass).
live:
	@echo "TODO"; exit 1
