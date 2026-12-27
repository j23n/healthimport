# Every command a contributor, an agent and CI run. The targets follow the build contract the j23n
# apps share (j23n/apple-ci); .apple-ci/apple.mk is a copy of its rules.

SHELL := /bin/bash

PROJECT_SPEC := project.yml
PROJECT_INPUTS := Config/Project.xcconfig $(shell find App Probe -type d)
XCODEPROJ := HealthImport.xcodeproj
SCHEME := HealthImport
PLATFORMS := ios
SWIFT_PACKAGES := .
PROBE_REPORT ?= $(CURDIR)/.build/probe/report.json

include .apple-ci/apple.mk

.PHONY: help bootstrap test test-tools probe screens boot-simulator ci-linux ci-macos clean

help:
	@echo "make bootstrap   XcodeGen and the Xcode project"
	@echo "make test        the package's and the tools' tests (macOS and Linux)"
	@echo "make build       the app for the iOS Simulator, unsigned"
	@echo "make screens     imports a made-up export with the app in the iOS Simulator, with a picture of each screen"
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
probe: project boot-simulator
	@mkdir -p '$(dir $(PROBE_REPORT))' && rm -f '$(PROBE_REPORT)'
	TEST_RUNNER_PROBE_REPORT='$(PROBE_REPORT)' $(MAKE) --no-print-directory test-app SCHEME=HealthProbe UNSIGNED="$(SIGNED_LOCALLY)"
	@set -o pipefail; python3 tools/probe_report.py '$(PROBE_REPORT)' | tee '$(dir $(PROBE_REPORT))report.md'

# The pictures end up in .build/probe, next to the probe's report, which CI keeps. A failed test keeps its pictures too.
screens: project boot-simulator
	@rm -rf .build/probe/screens && mkdir -p .build/probe
	$(MAKE) --no-print-directory test-app UNSIGNED="$(SIGNED_LOCALLY)"; status=$$?; \
	xcrun xcresulttool export attachments --path '$(TEST_RESULTS)/ios.xcresult' --output-path .build/probe/screens; exit $$status

# A simulator that starts for the first time is slow to launch apps and to reset Health's permissions, and
# the UI tests give up. So it finishes starting before anything is built.
boot-simulator:
	@id=$$(xcrun simctl list devices available --json | python3 tools/simulator.py '$(IOS_SIMULATOR)') && xcrun simctl bootstatus "$$id" -b

ci-linux: test

ci-macos: test probe screens

clean:
	rm -rf $(XCODEPROJ) .build
