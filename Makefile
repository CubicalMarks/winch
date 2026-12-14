SWIFT ?= swift
PREFIX ?= $(HOME)/.local

.PHONY: build test install

build:
	$(SWIFT) build -c release

test:
	$(SWIFT) test

install: build
	install -d "$(PREFIX)/bin"
	bin_dir="$$($(SWIFT) build -c release --show-bin-path)" && \
	    install -m 755 "$$bin_dir/winch" "$(PREFIX)/bin/winch"
