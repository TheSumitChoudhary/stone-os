TARGET = aarch64-unknown-none
GUEST = target/$(TARGET)/release
PUBLISHER = target/release/stone-release
WORK ?= $(CURDIR)/work

.PHONY: build run test serve
build:
	cargo build --locked --release -p stone-release
	mkdir -p "$(WORK)"
	test -f "$(WORK)/keys/dev.pub" || $(PUBLISHER) keygen "$(WORK)/keys"
	test -f "$(WORK)/qa/dev.pub" || $(PUBLISHER) keygen "$(WORK)/qa"
	STONE_TEST_KEY="$(abspath $(WORK))/qa/dev.pub" STONE_VERIFY_KEY="$(abspath $(WORK))/keys/dev.pub" cargo build --locked --release --target $(TARGET) -p stone-kernel -p stone-init
	test -f "$(WORK)/components.img" || $(PUBLISHER) disk "$(WORK)/components.img"

run: build
	tools/run-guest $(GUEST)/stone-kernel $(GUEST)/stone-init "$(WORK)/components.img"

test:
	python3 tools/test_guest.py

serve:
	python3 tools/dev_feed.py serve "$(WORK)/feed"
