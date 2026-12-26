# Every command a contributor, an agent and CI run. The targets follow the build contract the j23n
# apps share (j23n/apple-ci); .apple-ci/apple.mk is a copy of its rules.

SHELL := /bin/bash

PROJECT_SPEC := project.yml
PROJECT_INPUTS := Probe/Config/Project.xcconfig $(shell find Probe -type d)
XCODEPROJ := HealthImport.xcodeproj
SCHEME := HealthProbe
PLATFORMS := ios
SWIFT_PACKAGES := .
PROBE_REPORT ?= $(CURDIR)/.build/probe/report.json

include .apple-ci/apple.mk

.PHONY: help bootstrap test test-tools probe ci-linux ci-macos clean

help:
	@echo "make bootstrap   XcodeGen and the Xcode project"
	@echo "make test        the package's and the tools' tests (macOS and Linux)"
	@echo "make build       the probe for the iOS Simulator, unsigned"
	@echo "make probe       runs the probe in the iOS Simulator and compares HealthKit with coverage.json"
	@echo "make ci-linux | ci-macos   what CI runs"

bootstrap: tools project

# The tools' tests run the import-plan command that swift-test builds.
test: swift-test
	@$(MAKE) --no-print-directory test-tools

test-tools:
	cd tools/export-check && python3 -m unittest test_check_export
	python3 -m unittest discover -s tools -p 'test_*.py'

# HealthKit works only in an app with its entitlement, which an unsigned build leaves out, so this one
# is signed to run locally, without a team.
probe: project
	@mkdir -p '$(dir $(PROBE_REPORT))' && rm -f '$(PROBE_REPORT)'
	TEST_RUNNER_PROBE_REPORT='$(PROBE_REPORT)' $(MAKE) --no-print-directory test-app UNSIGNED="$(SIGNED_LOCALLY)"
	@set -o pipefail; python3 tools/probe_report.py '$(PROBE_REPORT)' | tee '$(dir $(PROBE_REPORT))report.md'

ci-linux: test

ci-macos: test probe

clean:
	rm -rf $(XCODEPROJ) .build
