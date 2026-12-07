TARGET = aarch64-unknown-none
GUEST = target/$(TARGET)/release
PUBLISHER = target/release/stone-release
WORK ?= $(CURDIR)/work

.PHONY: build run test
build:
	cargo build --locked --release -p stone-release
	mkdir -p "$(WORK)"
	test -f "$(WORK)/keys/dev.pub" || $(PUBLISHER) keygen "$(WORK)/keys"
	STONE_VERIFY_KEY="$(abspath $(WORK))/keys/dev.pub" cargo build --locked --release --target $(TARGET) -p stone-kernel -p stone-init
	test -f "$(WORK)/components.img" || $(PUBLISHER) disk "$(WORK)/components.img"

run: build
	tools/run-guest $(GUEST)/stone-kernel $(GUEST)/stone-init "$(WORK)/components.img"

test:
	python3 tools/test_guest.py
