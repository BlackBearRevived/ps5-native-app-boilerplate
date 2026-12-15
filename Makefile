# ps5-native-app-boilerplate - Linux/WSL build entry points.
# Copyright (C) 2026 BlackBearReloaded
# SPDX-License-Identifier: GPL-3.0-or-later

SHELL := /bin/bash
.DEFAULT_GOAL := app

-include .env

APP_DEFINITIONS ?=
APP_INCLUDE_PATHS ?=
APP_STATIC_ARCHIVES ?=
APP_RUNTIME_MODULES ?=
APP_WRAP_SYMBOLS ?=
APP_SOURCE_DIR ?=
APP_PARAM ?=
APP_SCE_SYS ?=
APP_ASSETS ?= assets
APP_ROOT_FILES ?=
APP_LAPY_HELPER ?= 0
PACBREW_PACKAGES ?=
PACBREW_INCLUDE_PATHS ?=
PACBREW_STATIC_ARCHIVES ?=
PS5_HOST ?=
FTP_PORT ?= 2121
PS5_FTP_USER ?= anonymous
PS5_FTP_PASSWORD ?= codex
DEPLOY_DRY_RUN ?= 0
TITLE_ID ?=
APP_NAME ?=
APP_CATEGORY ?= game
CONTENT_SUFFIX ?=
HOST_CC ?= clang
HOST_CXX ?= clang++
HOST_TEST_CFLAGS ?= -std=c11 -O2 -Wall -Wextra -Wpedantic -Werror \
	-ffunction-sections -fdata-sections
HOST_TEST_CXXFLAGS ?= -std=c++20 -O2 -Wall -Wextra -Wpedantic -Werror \
	-ffunction-sections -fdata-sections
HOST_TEST_LDFLAGS ?= -Wl,--gc-sections
GTEST_ARGS ?=
BUILD_JOBS ?= $(shell nproc 2>/dev/null || echo 2)
USE_CCACHE ?= 1
# Prefix for compile commands; empty with USE_CCACHE=0 or without ccache.
CCACHE := $(if $(filter 0,$(USE_CCACHE)),,$(shell command -v ccache 2>/dev/null))
HOST_SANITIZE := -g -fsanitize=address,undefined -fno-sanitize-recover=all
export BUILD_JOBS USE_CCACHE
export HOST_CC HOST_CXX HOST_TEST_CFLAGS HOST_TEST_CXXFLAGS HOST_TEST_LDFLAGS
export APP_DEFINITIONS APP_INCLUDE_PATHS APP_STATIC_ARCHIVES APP_RUNTIME_MODULES APP_WRAP_SYMBOLS
export APP_SOURCE_DIR APP_PARAM APP_SCE_SYS APP_ASSETS APP_ROOT_FILES
export APP_LAPY_HELPER
export PACBREW_PACKAGES PACBREW_INCLUDE_PATHS PACBREW_STATIC_ARCHIVES
export PS5_HOST FTP_PORT PS5_FTP_USER PS5_FTP_PASSWORD DEPLOY_DRY_RUN
export TITLE_ID APP_NAME APP_CATEGORY CONTENT_SUFFIX

RUNTIME := runtime/libc.prx
RUNTIME_INPUTS := tools/rebuild-libc.sh tools/build-host-tools.sh tools/ninja-build.sh \
	$(wildcard tooling/native/*.cpp tooling/native/*.hpp) \
	$(wildcard tooling/native/runtime/*.txt)
HOST_UNIT_TEST := build/tests/demo_renderer_tests

.PHONY: all app build init doctor test test-deps test-unit test-integration libc deps deps-all deps-verify deps-outdated deps-update deps-bundle pacbrew pacbrew-list assets-check format format-check tidy lint check sandbox-elevation-example update-check-example test-update-check self-update-helper self-update-example test-self-update deploy undeploy clean distclean help

all: app
build: app

init:
	@printf '%s\n' '==> [init] Configuring the application identity in sce_sys/param.json'
	@bash tools/init-project.sh sce_sys/param.json

doctor:
	@printf '%s\n' '==> [doctor] Checking the Linux/WSL host without changing it'
	@bash tools/doctor.sh

test: test-unit test-integration test-elevation test-update-check test-self-update

.PHONY: test-elevation
test-elevation:
	@bash tools/setup-native-dependencies.sh >/dev/null
	@mkdir -p build/tests
	@$(CCACHE) $(HOST_CXX) $(HOST_TEST_CXXFLAGS) -idirafter .deps/native/ps5-payload-sdk/target/include \
		-c tests/test_elevation.cpp -o build/tests/test_elevation.o
	@$(HOST_CXX) build/tests/test_elevation.o $(HOST_TEST_LDFLAGS) -o build/tests/test_elevation
	@build/tests/test_elevation
	@printf '%s\n' 'Resident/one-shot Lapy client, exchange, and proof checks passed.'

test-update-check:
	@mkdir -p build/tests
	@$(CCACHE) $(HOST_CXX) $(HOST_TEST_CXXFLAGS) $(HOST_SANITIZE) \
		-c tests/test_update_check.cpp -o build/tests/test_update_check.o
	@$(HOST_CXX) $(HOST_SANITIZE) build/tests/test_update_check.o $(HOST_TEST_LDFLAGS) \
		-o build/tests/test_update_check
	@build/tests/test_update_check
	@printf '%s\n' 'Update-check version, parsing and decision checks passed.'
test-self-update:
	@python3 tools/deps.py fetch miniz
	@rm -rf build/tests/self-update && mkdir -p build/tests/self-update
	@# Each file compiles on its own, in parallel, so ccache can keep it.
	@# gnu11: miniz 3.1 calls fseeko/ftello, which glibc hides under strict ISO C.
	@pids=; \
	for name in miniz miniz_tinfl miniz_tdef miniz_zip; do \
		$(CCACHE) $(HOST_CC) -std=gnu11 -O2 -w $(HOST_SANITIZE) \
			-c third_party/miniz/$$name.c -o build/tests/self-update/$$name.o & pids="$$pids $$!"; \
	done; \
	for source in tests/test_self_update.cpp examples/self-update-helper/updater.cpp \
			examples/self-update-helper/archive.cpp examples/self-update-helper/files.cpp; do \
		$(CCACHE) $(HOST_CXX) $(HOST_TEST_CXXFLAGS) $(HOST_SANITIZE) \
			-Ithird_party -Iexamples/self-update -Iexamples/update-check \
			-c $$source -o build/tests/self-update/$$(basename $$source .cpp).o & pids="$$pids $$!"; \
	done; \
	status=0; for pid in $$pids; do wait $$pid || status=1; done; exit $$status
	@$(HOST_CXX) $(HOST_SANITIZE) build/tests/self-update/*.o -pthread $(HOST_TEST_LDFLAGS) \
		-o build/tests/test_self_update
	@build/tests/test_self_update
	@printf '%s\n' 'Self-update check, download, staging, apply and refusal checks passed.'

test-deps:
	@printf '%s\n' '==> [test-deps] Fetching the pinned host-only GoogleTest source'
	@bash tools/setup-test-dependencies.sh >/dev/null

test-unit:
	@bash tools/build-tests.sh
	@printf '%s\n' '==> [test-unit] Running host-native GoogleTest application tests'
	@$(HOST_UNIT_TEST) $(GTEST_ARGS)

test-integration:
	@printf '%s\n' '==> [test-integration] Running host tooling integration tests'
	@python3 -m unittest discover -s tests -p 'test_*.py' -v

# Every pin is in deps.json; tools/deps.py and docs/DEPENDENCIES.md explain the rest.
deps: test-deps
	@printf '%s\n' '==> [deps] Fetching declared native dependencies'
	@python3 tools/deps.py fetch --group source
	@bash tools/setup-native-dependencies.sh
	@bash tools/setup-pacbrew-dependencies.sh --environment

deps-all:
	@printf '%s\n' '==> [deps] Fetching every entry of deps.json'
	@python3 tools/deps.py fetch

deps-verify:
	@python3 tools/deps.py verify

deps-outdated:
	@python3 tools/deps.py outdated

# make deps-update NAME=<entry>|all [TO=<tag, branch or commit>]
deps-update:
	@test -n "$(NAME)" || { echo 'usage: make deps-update NAME=<entry>|all [TO=<version>]' >&2; exit 2; }
	@python3 tools/deps.py update $(if $(filter all,$(NAME)),--all,$(NAME)) $(if $(TO),--to $(TO))

deps-bundle:
	@mkdir -p dist
	@python3 tools/deps.py bundle dist/$(notdir $(CURDIR))-source.tar.gz

pacbrew:
	@printf '%s\n' '==> [pacbrew] Fetching the pinned prebuilt ports sysroot'
	@bash tools/setup-pacbrew-dependencies.sh --all

pacbrew-list:
	@printf '%s\n' '==> [pacbrew] Listing available pkg-config modules'
	@bash tools/setup-pacbrew-dependencies.sh --list

assets-check:
	@printf '%s\n' '==> [assets] Validating icon, backgrounds, and selection audio'
	@bash tools/validate-assets.sh

libc:
	@printf '%s\n' '==> [libc] Rebuilding and verifying the clean-room runtime'
	@bash tools/rebuild-libc.sh

$(RUNTIME): $(RUNTIME_INPUTS)
	@printf '%s\n' '==> [libc] Generating the missing or outdated runtime'
	@bash tools/rebuild-libc.sh

app: $(RUNTIME)
	@printf '%s\n' '==> [app] Compiling, linking, signing, and assembling the app folder'
	@bash tools/build.sh Folder

sandbox-elevation-example: $(RUNTIME)
	@printf '%s\n' '==> [sandbox-elevation] Building the embedded upstream-Lapy proof folder and ZIP'
	@APP_SOURCE_DIR=examples/sandbox-elevation/src \
		APP_PARAM=examples/sandbox-elevation/sce_sys/param.json \
		APP_SCE_SYS=sce_sys APP_ASSETS= APP_LAPY_HELPER=1 \
		bash tools/build.sh Folder

update-check-example: $(RUNTIME)
	@printf '%s\n' '==> [update-check] Building the catalog update-check example title'
	@APP_SOURCE_DIR=examples/update-check \
		APP_PARAM=examples/update-check/sce_sys/param.json \
		APP_SCE_SYS=sce_sys APP_ASSETS=examples/update-check/assets \
		PACBREW_PACKAGES="libcurl $(PACBREW_PACKAGES)" \
		APP_WRAP_SYMBOLS="fcntl $(APP_WRAP_SYMBOLS)" \
		bash tools/build.sh Folder

SELF_UPDATE_HELPER := build/self-update/self-updater.elf

self-update-helper:
	@printf '%s\n' '==> [self-update] Building the helper for the payload loader'
	@bash tools/setup-native-dependencies.sh >/dev/null
	@python3 tools/deps.py fetch miniz
	@$(MAKE) --no-print-directory -s -j$(BUILD_JOBS) -C examples/self-update-helper \
		PS5_PAYLOAD_SDK="$(CURDIR)/.deps/native/ps5-payload-sdk" CCACHE="$(CCACHE)" \
		OUTPUT="$(CURDIR)/$(SELF_UPDATE_HELPER)"
	@python3 tools/validate-loader-elf.py "$(SELF_UPDATE_HELPER)"

self-update-example: $(RUNTIME) self-update-helper
	@printf '%s\n' '==> [self-update] Building the self-update example title'
	@APP_SOURCE_DIR=examples/self-update \
		APP_PARAM=examples/self-update/sce_sys/param.json \
		APP_SCE_SYS=sce_sys APP_ASSETS=examples/self-update/assets \
		APP_INCLUDE_PATHS="examples/update-check $(APP_INCLUDE_PATHS)" \
		PACBREW_PACKAGES="libcurl $(PACBREW_PACKAGES)" \
		APP_WRAP_SYMBOLS="fcntl $(APP_WRAP_SYMBOLS)" \
		APP_ROOT_FILES="$(SELF_UPDATE_HELPER) $(APP_ROOT_FILES)" \
		bash tools/build.sh Folder

deploy:
	@printf '%s\n' '==> [deploy] Building and publishing the app folder over FTP'
	@bash tools/deploy.sh

undeploy:
	@printf '%s\n' '==> [undeploy] Removing staged development files for this title over FTP'
	@bash tools/deploy.sh undeploy

format:
	@printf '%s\n' '==> [format] Formatting C and C++ sources'
	@bash tools/run_clang_format.sh

format-check:
	@printf '%s\n' '==> [format] Checking C and C++ formatting'
	@bash tools/run_clang_format.sh --check

tidy:
	@printf '%s\n' '==> [tidy] Running Clang static analysis'
	@bash tools/run_clang_tidy.sh

lint:
	@printf '%s\n' '==> [lint] Running source, metadata, and shell checks'
	@bash tools/lint.sh

check: lint test app

clean:
	@printf '%s\n' '==> [clean] Removing generated build outputs'
	@rm -rf -- build dist
	@rm -f -- $(RUNTIME)

distclean: clean
	@printf '%s\n' '==> [distclean] Removing fetched dependencies and download caches'
	@python3 tools/deps.py clean
	@rm -rf -- .deps

help:
	@printf '%s\n' \
	  'make                 Generate libc.prx and build the Hello World folder' \
	  'make init TITLE_ID=PPSA12345 APP_NAME="My App"  Configure app identity' \
	  'make doctor          Check required and optional Linux/WSL tools' \
	  'make test            Run all host unit and integration tests' \
	  'make test-deps       Fetch verified host-only GoogleTest source' \
	  'make test-unit       Run host-native GoogleTest application tests' \
	  'make test-integration  Run host tooling integration tests' \
	  'make deps            Fetch the dependencies a build needs (deps.json)' \
	  'make deps-all        Fetch every entry of deps.json, PacBrew and Lapy included' \
	  'make deps-verify     Check placed dependencies against deps.json' \
	  'make deps-outdated   List dependencies with a newer upstream version' \
	  'make deps-update NAME=<entry>|all [TO=<version>]  Move a dependency to a newer version' \
	  'make deps-bundle     Write the source bundle: repository plus fetched sources' \
	  'make pacbrew         Fetch the pinned PacBrew ports sysroot' \
	  'make pacbrew-list    List PacBrew pkg-config module names' \
	  'make assets-check    Validate the current presentation assets' \
	  'make libc            Force a deterministic runtime/libc.prx rebuild' \
	  'make format          Apply the shared Clang formatting policy' \
	  'make format-check    Check formatting without modifying files' \
	  'make tidy            Run the shared Clang static-analysis policy' \
	  'make lint            Run format, tidy, metadata, and shell checks' \
	  'make check           Run lint and build the skeleton app' \
	  'make sandbox-elevation-example  Build the official-Lapy client proof folder and ZIP' \
	  'make update-check-example  Build the catalog update-check example title' \
	  'make test-update-check     Run the update-check host tests' \
	  'make self-update-example   Build the self-update example title and its helper' \
	  'make test-self-update      Run the self-update host tests' \
	  'make deploy PS5_HOST=<address>  Build and FTP-deploy the app folder' \
	  'make undeploy PS5_HOST=<address>  Remove this title from /data/homebrew' \
	  'Build variables:     APP_DEFINITIONS, APP_INCLUDE_PATHS, APP_STATIC_ARCHIVES, APP_RUNTIME_MODULES, APP_WRAP_SYMBOLS, APP_LAPY_HELPER' \
	  'PacBrew variables:   PACBREW_PACKAGES, PACBREW_INCLUDE_PATHS, PACBREW_STATIC_ARCHIVES' \
	  'Deploy variables:    FTP_PORT=2121, DEPLOY_DRY_RUN=0|1' \
	  'Local defaults:      Copy .env.example to the ignored .env file' \
	  'Build speed:         BUILD_JOBS defaults to all CPUs; USE_CCACHE=0 disables ccache' \
	  'make clean           Remove build/, dist/, and generated libc.prx' \
	  'make distclean       Also remove fetched dependencies and the .deps/ cache'
