WORK ?= $(CURDIR)/work
GUEST = target/ada-guest
PUBLISHER = target/release/stone-release
ADA_GNATMAKE ?= gnatmake

.PHONY: build run test serve publisher guest-deps test-format
publisher: target/ada-host/stone-release
	mkdir -p target/release
	ln -sfn ../ada-host/stone-release $(PUBLISHER)

target/ada-host/stone-release: $(wildcard ada/common/* ada/release/*)
	mkdir -p target/ada-host
	cd target/ada-host && flock .build.lock $(ADA_GNATMAKE) -q -gnat2022 -O2 -I../../ada/common -I../../ada/release ../../ada/release/stone_release.adb -o stone-release -largs -lsodium

guest-deps: target/ada-deps/.built
target/ada-deps/.built: tools/ada_deps.py $(wildcard ada/config/*.h ada/config/arch/*.h)
	python3 tools/ada_deps.py target/ada-deps
	touch $@

build: publisher guest-deps
	mkdir -p "$(WORK)"
	test -f "$(WORK)/keys/dev.pub" || $(PUBLISHER) keygen "$(WORK)/keys"
	test -f "$(WORK)/qa/dev.pub" || $(PUBLISHER) keygen "$(WORK)/qa"
	python3 tools/build_ada_guest.py $(GUEST) "$(WORK)/keys/dev.pub" "$(WORK)/qa/dev.pub"
	test -f "$(WORK)/components.img" || $(PUBLISHER) disk "$(WORK)/components.img"

run: build
	tools/run-guest $(GUEST)/stone-kernel $(GUEST)/stone-init "$(WORK)/components.img"

test-format: publisher
	mkdir -p target/format-tests
	cd target/format-tests && $(ADA_GNATMAKE) -q -gnat2022 -gnata -O2 -I../../ada/common -I../../ada/release ../../tests/format_tests.adb -o format-tests -largs -lsodium
	target/format-tests/format-tests

test:
	python3 tools/test_guest.py

serve:
	python3 tools/dev_feed.py serve "$(WORK)/feed"
