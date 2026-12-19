PYTHON ?= python3
PLATFORM ?= mlp1
WORKSPACE_ROOT ?= $(abspath ..)
CATASTROPHE_DIR ?= $(WORKSPACE_ROOT)/Catastrophe
MLP1_TOOLCHAIN_IMAGE ?= $(shell $(PYTHON) -c 'import json; print(json.load(open("release-lock.json"))["mlp1_toolchain_image"])')
MLP1_CONTAINER_REPO ?= /workspace/$(notdir $(CURDIR))
PAK_VERSION ?= $(shell $(PYTHON) -c 'import json; print(json.load(open("release-lock.json"))["pak_version"])')
FLOOR_PAK_VERSION ?= $(shell $(PYTHON) -c 'import json; print(json.load(open("release-lock.json"))["floor_version"])')
MIN_LEAF_VERSION ?= $(shell $(PYTHON) -c 'import json; print(json.load(open("release-lock.json"))["min_leaf_version"])')
MIN_JAWAKA_VERSION ?= $(shell $(PYTHON) -c 'import json; print(json.load(open("release-lock.json"))["min_jawaka_version"])')

XYLEM_LOCK := locks/xylem.lock.json
XYLEM_IMAGE ?= ghcr.io/utility-muffin-research-kitchen/xylem-toolchain@sha256:060271ce8aa5d90043ed1b753da5c76e459d2fbd28628a4bfa96e0ae7eff40e7
XYLEM_CATASTROPHE_COMMIT := $(shell $(PYTHON) -c 'import json; print(json.load(open("locks/xylem.lock.json"))["catastrophe_commit"])')
XYLEM_CATASTROPHE_REPO := $(shell $(PYTHON) -c 'import json; print(json.load(open("locks/xylem.lock.json"))["catastrophe_repo"])')
XYLEM_CAT_SIBLING := $(WORKSPACE_ROOT)/Catastrophe-xylem
XYLEM_CAT_FETCHED := $(CURDIR)/build/deps/Catastrophe-xylem
XYLEM_CATASTROPHE_DIR ?= $(if $(wildcard $(XYLEM_CAT_SIBLING)/include/catastrophe.h),$(XYLEM_CAT_SIBLING),$(XYLEM_CAT_FETCHED))
XYLEM_CATASTROPHE_DIR := $(abspath $(XYLEM_CATASTROPHE_DIR))
ifeq ($(XYLEM_CATASTROPHE_DIR),$(XYLEM_CAT_FETCHED))
XYLEM_CAT_READY := $(CURDIR)/build/deps/.catastrophe-xylem-$(XYLEM_CATASTROPHE_COMMIT)
else
XYLEM_CAT_READY := $(XYLEM_CATASTROPHE_DIR)/include/catastrophe.h
endif

.PHONY: fetch-sources runtime-mlp1 app-mlp1 ui-mlp1 rchash-mlp1 rchash-xylem verify-rchash-xylem ui-mlp1-xylem ui-rgdsplus-xylem package-platform package-mlp1 package-floor-mlp1 package-mlp1-xylem package-rgdsplus-xylem audit-abi-xylem dist-pakrat catalog-fixture catalog-selection-smoke test-package test-package-mlp1 test-package-xylem test-version-gate test-version-metadata test-app-imports test-network-fixtures test-account-guard test-precache-fixtures test-chd-reader baseline-app test-state-compat dist-source test-dist-source clean

ifeq ($(XYLEM_CATASTROPHE_DIR),$(XYLEM_CAT_FETCHED))
$(XYLEM_CAT_READY):
	rm -rf "$(XYLEM_CAT_FETCHED)"
	@mkdir -p "$(XYLEM_CAT_FETCHED)" "$(dir $(XYLEM_CAT_READY))"
	git -C "$(XYLEM_CAT_FETCHED)" init --quiet
	git -C "$(XYLEM_CAT_FETCHED)" fetch --quiet --depth=1 "$(XYLEM_CATASTROPHE_REPO)" "$(XYLEM_CATASTROPHE_COMMIT)"
	git -C "$(XYLEM_CAT_FETCHED)" checkout --quiet --detach FETCH_HEAD
	@touch "$@"
else
$(XYLEM_CAT_READY):
	@echo "Xylem Catastrophe was not found at $(XYLEM_CATASTROPHE_DIR)" >&2; exit 1
endif

fetch-sources:
	./scripts/fetch-sources.sh

runtime-mlp1: fetch-sources
	./scripts/build-runtime-cpython.sh

app-mlp1: fetch-sources
	./scripts/assemble-app.sh

rchash-mlp1: fetch-sources
	./scripts/build-rchash.sh

ui-mlp1:
	./scripts/verify-catastrophe.sh "$(CATASTROPHE_DIR)"
	docker run --rm \
		--user "$$(id -u):$$(id -g)" \
		-e SOURCE_DATE_EPOCH="$$( $(PYTHON) -c 'import json; print(json.load(open("locks/runtime.lock.json"))["source_date_epoch"])' )" \
		-v "$(WORKSPACE_ROOT):/workspace" \
		-w "$(MLP1_CONTAINER_REPO)" \
		"$(MLP1_TOOLCHAIN_IMAGE)" \
		make -f ports/mlp1/Makefile BUILD_DIR=build/mlp1 CATASTROPHE_DIR=/workspace/$(notdir $(CATASTROPHE_DIR))

rchash-xylem: fetch-sources
	XYLEM_LOCK="$(CURDIR)/$(XYLEM_LOCK)" \
	XYLEM_IMAGE="$(XYLEM_IMAGE)" \
	DOCKER_PLATFORM=linux/arm64 \
	./scripts/build-rchash.sh "$(CURDIR)/build/xylem/rchash"

verify-rchash-xylem: fetch-sources
	FORCE=1 \
	XYLEM_LOCK="$(CURDIR)/$(XYLEM_LOCK)" \
	XYLEM_IMAGE="$(XYLEM_IMAGE)" \
	DOCKER_PLATFORM=linux/arm64 \
	./scripts/build-rchash.sh "$(CURDIR)/build/xylem/rchash"

ui-mlp1-xylem: $(XYLEM_CAT_READY)
	LOCK_FILE="$(CURDIR)/$(XYLEM_LOCK)" ./scripts/verify-catastrophe.sh "$(XYLEM_CATASTROPHE_DIR)"
	docker run --rm --platform linux/arm64 \
		--user "$$(id -u):$$(id -g)" \
		-e SOURCE_DATE_EPOCH="$$( $(PYTHON) -c 'import json; print(json.load(open("locks/runtime.lock.json"))["source_date_epoch"])' )" \
		-v "$(CURDIR):/src" \
		-v "$(XYLEM_CATASTROPHE_DIR):/catastrophe:ro" \
		-w /src \
		"$(XYLEM_IMAGE)" \
		bash -c 'make -f ports/mlp1/Makefile ui BUILD_DIR=build/mlp1-xylem PLATFORM_DEFINE=PLATFORM_MLP1 CATASTROPHE_DIR=/catastrophe'

ui-rgdsplus-xylem: $(XYLEM_CAT_READY)
	LOCK_FILE="$(CURDIR)/$(XYLEM_LOCK)" ./scripts/verify-catastrophe.sh "$(XYLEM_CATASTROPHE_DIR)"
	docker run --rm --platform linux/arm64 \
		--user "$$(id -u):$$(id -g)" \
		-e SOURCE_DATE_EPOCH="$$( $(PYTHON) -c 'import json; print(json.load(open("locks/runtime.lock.json"))["source_date_epoch"])' )" \
		-v "$(CURDIR):/src" \
		-v "$(XYLEM_CATASTROPHE_DIR):/catastrophe:ro" \
		-w /src \
		"$(XYLEM_IMAGE)" \
		bash -c 'make -f ports/mlp1/Makefile ui BUILD_DIR=build/rgdsplus-xylem PLATFORM_DEFINE=PLATFORM_RGDSPLUS CATASTROPHE_DIR=/catastrophe'

package-platform:
	@case "$(PLATFORM)" in \
		mlp1) $(MAKE) package-mlp1 ;; \
		mlp1-xylem) $(MAKE) package-mlp1-xylem ;; \
		rgdsplus-xylem) $(MAKE) package-rgdsplus-xylem ;; \
		*) echo "unsupported Leaf-RAOfflineProxy-Pak platform: $(PLATFORM)" >&2; exit 1 ;; \
	esac

package-mlp1: runtime-mlp1 app-mlp1 rchash-mlp1 ui-mlp1
	$(PYTHON) scripts/package_mlp1.py \
		--pak-version "$(PAK_VERSION)" \
		--min-leaf-version "$(MIN_LEAF_VERSION)" \
		--min-jawaka-version "$(MIN_JAWAKA_VERSION)"

package-floor-mlp1: ui-mlp1
	$(PYTHON) scripts/package_floor.py \
		--pak-version "$(FLOOR_PAK_VERSION)" \
		--min-leaf-version "$(MIN_LEAF_VERSION)" \
		--min-jawaka-version "$(MIN_JAWAKA_VERSION)"

package-mlp1-xylem: app-mlp1 rchash-xylem ui-mlp1-xylem
	$(PYTHON) scripts/package_mlp1.py \
		--platform mlp1-xylem \
		--pak-version "$(PAK_VERSION)"
	XYLEM_IMAGE="$(XYLEM_IMAGE)" bash scripts/audit-abi-xylem.sh build/mlp1-xylem/package/RAOfflineProxy.pak || { rm -f dist/RAOfflineProxy.mlp1-xylem.pak.zip; exit 1; }

package-rgdsplus-xylem: app-mlp1 rchash-xylem ui-rgdsplus-xylem
	$(PYTHON) scripts/package_mlp1.py \
		--platform rgdsplus-xylem \
		--pak-version "$(PAK_VERSION)"
	XYLEM_IMAGE="$(XYLEM_IMAGE)" bash scripts/audit-abi-xylem.sh build/rgdsplus-xylem/package/RAOfflineProxy.pak || { rm -f dist/RAOfflineProxy.rgdsplus-xylem.pak.zip; exit 1; }

audit-abi-xylem:
	XYLEM_IMAGE="$(XYLEM_IMAGE)" bash scripts/audit-abi-xylem.sh build/mlp1-xylem/package/RAOfflineProxy.pak
	XYLEM_IMAGE="$(XYLEM_IMAGE)" bash scripts/audit-abi-xylem.sh build/rgdsplus-xylem/package/RAOfflineProxy.pak

dist-pakrat: package-mlp1 package-mlp1-xylem package-rgdsplus-xylem
	@mkdir -p dist
	@cp build/mlp1/RAOfflineProxy.mlp1.pak.zip dist/RAOfflineProxy.mlp1.pak.zip
	@$(PYTHON) -c 'import hashlib, sys; [print(hashlib.sha256(open(p, "rb").read()).hexdigest() + "  " + p) for p in sys.argv[1:]]' \
		dist/RAOfflineProxy.mlp1.pak.zip \
		dist/RAOfflineProxy.mlp1-xylem.pak.zip \
		dist/RAOfflineProxy.rgdsplus-xylem.pak.zip

catalog-fixture:
	$(PYTHON) scripts/build-catalog-fixture.py

catalog-selection-smoke:
	bash scripts/catalog-selection-smoke.sh

test-app-imports: app-mlp1
	$(PYTHON) scripts/app-imports-test.py

test-network-fixtures: app-mlp1
	$(PYTHON) scripts/network-fixture-test.py

test-account-guard: app-mlp1
	$(PYTHON) scripts/account-guard-test.py

test-precache-fixtures: app-mlp1
	$(PYTHON) scripts/precache-fixture-test.py

test-chd-reader: fetch-sources
	$(PYTHON) scripts/chd-reader-test.py

# Corresponding source for the package this commit builds: the repo at HEAD,
# every locked input, and the locked Catastrophe trees, in one archive that
# rebuilds with no network. See README "Corresponding source".
dist-source: fetch-sources $(XYLEM_CAT_READY)
	$(PYTHON) scripts/dist-source.py \
		--catastrophe "$(CATASTROPHE_DIR)" \
		--catastrophe-xylem "$(XYLEM_CATASTROPHE_DIR)"

# With DIST_SOURCE_REBUILD=1 the comparison needs this checkout's packages,
# so they become prerequisites (built once per make invocation).
test-dist-source: app-mlp1 dist-source $(if $(filter 1,$(DIST_SOURCE_REBUILD)),package-mlp1 package-floor-mlp1 package-mlp1-xylem package-rgdsplus-xylem)
	$(PYTHON) scripts/dist-source-determinism-test.py
	XYLEM_IMAGE="$(XYLEM_IMAGE)" bash scripts/dist-source-test.sh

baseline-app:
	./scripts/build-baseline-app.sh

test-state-compat: app-mlp1 baseline-app
	$(PYTHON) scripts/state-compat-test.py

test-version-gate:
	bash scripts/leaf-version-gate-test.sh

test-version-metadata:
	$(PYTHON) scripts/version-metadata-test.py

test-package-mlp1: package-mlp1 package-floor-mlp1
	$(PYTHON) scripts/package_check.py --platform mlp1

test-package-xylem: package-mlp1-xylem package-rgdsplus-xylem
	$(PYTHON) scripts/package_check.py --platform mlp1-xylem
	$(PYTHON) scripts/package_check.py --platform rgdsplus-xylem

test-package: test-package-mlp1 test-package-xylem

clean:
	rm -rf build/catalog-fixture build/mlp1/rchash \
		build/mlp1/package build/mlp1/floor/package \
		build/mlp1/RAOfflineProxy.mlp1.pak.zip \
		build/mlp1/floor/RAOfflineProxy.mlp1.pak.zip \
		build/mlp1/bin/raofflineproxy-ui build/mlp1/bin/raofflineproxy-floor \
		build/xylem build/mlp1-xylem build/rgdsplus-xylem \
		dist/RAOfflineProxy.mlp1.pak.zip \
		dist/RAOfflineProxy.mlp1-xylem.pak.zip \
		dist/RAOfflineProxy.rgdsplus-xylem.pak.zip
