SWIFT ?= swift
PREFIX ?= $(HOME)/.local
export CODESIGN_IDENTITY
SWIFT_FORMAT_PATHS := Package.swift Sources Tests

.PHONY: build clean test test-switcher lint format install install-agent site-docs check-site-docs

build:
	$(SWIFT) build -c release

clean:
	$(SWIFT) package clean

test:
	$(SWIFT) test

test-switcher:
	WINCH_TEST_SWITCHER=1 $(SWIFT) test --filter switcherBackgroundLifecycle

lint:
	$(SWIFT) format lint --strict --recursive --configuration .swift-format $(SWIFT_FORMAT_PATHS)

format:
	$(SWIFT) format format --in-place --recursive --configuration .swift-format $(SWIFT_FORMAT_PATHS)

install: build
	bin_dir="$$($(SWIFT) build -c release --show-bin-path)" && \
	    /bin/sh scripts/install-binaries.sh "$$bin_dir" "$(PREFIX)/bin"

install-agent: install
	/bin/sh scripts/install-agent.sh "$(PREFIX)"

site-docs:
	node scripts/site-docs.mjs

check-site-docs:
	node scripts/site-docs.mjs --check
