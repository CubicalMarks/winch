SWIFT ?= swift
APP_DIR ?= /Applications
PREFIX ?= $(HOME)/.local
RELEASE_TAG ?= v$(shell cat VERSION)-local
export RELEASE_TAG
export CODESIGN_IDENTITY
SWIFT_FORMAT_PATHS := Package.swift Plugins Sources Tests scripts/DiskImage.swift scripts/BenchmarkWindows.swift

.PHONY: build dev clean test test-switcher lint format install install-app install-agent release test-release dmg-tools dmg-preview sign-release site-docs check-site-docs

build:
	$(SWIFT) build -c release

dev:
	$(SWIFT) build

release:
	@/bin/sh scripts/version.sh >/dev/null
	$(SWIFT) build -c release --arch arm64 -Xswiftc -DWINCH_RELEASE
	bin_dir="$$($(SWIFT) build -c release --arch arm64 --show-bin-path)" && \
	    /bin/sh scripts/package-release.sh "$$bin_dir"

test-release: release
	/bin/sh scripts/test-release.sh
	/usr/bin/python3 -B scripts/test-sign-release.py

dmg-tools:
	/usr/bin/python3 -m venv build/dmg-env
	build/dmg-env/bin/python -m pip install --only-binary=:all: dmgbuild==1.6.5 ds-store==1.3.1 mac-alias==2.2.2

dmg-preview: release
	build/dmg-env/bin/python scripts/build-dmg.py build/release/winch-macos-arm64.zip build/Winch-preview.dmg

sign-release:
	/usr/bin/python3 -B scripts/sign_release.py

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
	install -d "$(PREFIX)/share/man/man1"
	install -C -m 644 docs/winch.1 "$(PREFIX)/share/man/man1/winch.1"

install-app: build
	bin_dir="$$($(SWIFT) build -c release --show-bin-path)" && \
	    /bin/sh scripts/package-release.sh "$$bin_dir" --install-app "$(APP_DIR)"

install-agent: install
	/bin/sh scripts/install-agent.sh "$(PREFIX)"

site-docs:
	node scripts/site-docs.mjs

check-site-docs:
	node scripts/site-docs.mjs --check
