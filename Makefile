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
	tools/run-guest $(GUEST)/Image - "$(WORK)/components.img"

test-format: publisher
	mkdir -p target/format-tests
	cd target/format-tests && $(ADA_GNATMAKE) -q -gnat2022 -gnata -O2 -I../../ada/common -I../../ada/release ../../tests/format_tests.adb -o format-tests -largs -lsodium
	target/format-tests/format-tests

test:
	python3 tools/test_guest.py

serve:
	python3 tools/dev_feed.py serve "$(WORK)/feed"

AARCH64_CC ?= aarch64-linux-gnu-gcc
PROBE = target/boot-probe
PROBE_FLAGS = -Os -fpie -fno-stack-protector -mgeneral-regs-only -mstrict-align -ffunction-sections -fdata-sections
PROBE_ADA = $(PROBE_FLAGS) -gnat2022 -gnatec=$(CURDIR)/ada/config/guest.adc -I$(CURDIR)/ada/boot

.PHONY: boot-probe
boot-probe: $(PROBE)/probe-boot-v4.img target/boot-host/stone-dtb target/boot-host/stone-phone-check

target/boot-host/stone-dtb: $(wildcard ada/boot/native_boards.*) ada/boot/stone_dtb.adb ada/boot/boot_trees.ads ada/boot/boot_trees.adb
	mkdir -p $(@D)
	cd $(@D) && $(ADA_GNATMAKE) -q -gnat2022 -gnata -O2 -I../../ada/boot ../../ada/boot/stone_dtb.adb -o stone-dtb

$(PROBE)/Image: $(wildcard ada/boot/probe* ada/boot/boot_trees.* ada/boot/firmware_result.*) ada/arch/memory.S ada/config/guest.adc
	mkdir -p $(@D)
	cd $(@D) && $(AARCH64_CC) $(PROBE_ADA) -c ../../ada/boot/boot_trees.adb
	cd $(@D) && $(AARCH64_CC) $(PROBE_ADA) -c ../../ada/boot/probe_main.adb
	cd $(@D) && $(AARCH64_CC) -c ../../ada/boot/probe_entry.S ../../ada/arch/memory.S
	cd $(@D) && aarch64-linux-gnu-nm -u boot_trees.o probe_main.o | awk '/__gnat_rcheck_/ {print $$NF}' | sort -u | awk 'BEGIN {print ".text"} {print ".global " $$1 "\n" $$1 ": b stone_panic"}' > checks.S
	cd $(@D) && $(AARCH64_CC) -static -nostdlib -no-pie -Wl,--gc-sections,--build-id=none,-T,../../ada/boot/probe.ld probe_entry.o probe_main.o boot_trees.o memory.o checks.S -lgcc -o probe.elf
	aarch64-linux-gnu-objcopy -O binary $(@D)/probe.elf $@.tmp
	mv $@.tmp $@

ADB ?= adb
.PHONY: phone-check
phone-check: target/boot-host/stone-phone-check
	@$(ADB) -d shell -T 'for p in ro.product.device ro.boot.hardware.sku ro.board.platform ro.boot.slot_suffix ro.boot.flash.locked ro.boot.vbmeta.device_state ro.boot.verifiedbootstate; do getprop "$$p"; done' | $<

target/boot-host/stone-phone-check: ada/boot/stone_phone_check.adb
	mkdir -p $(@D)
	cd $(@D) && $(ADA_GNATMAKE) -q -gnat2022 -O2 ../../ada/boot/stone_phone_check.adb -o stone-phone-check

target/boot-host/stone-probe-image: ada/boot/stone_probe_image.adb $(wildcard ada/common/stone_types.*)
	mkdir -p $(@D)
	cd $(@D) && $(ADA_GNATMAKE) -q -gnat2022 -gnata -O2 -I../../ada/common ../../ada/boot/stone_probe_image.adb -o stone-probe-image

$(PROBE)/probe-boot-v4.img: $(PROBE)/Image target/boot-host/stone-probe-image
	@set -eu; tmp=$$(mktemp -d "$(@D)/package.XXXXXX"); trap 'rm -rf "$$tmp"' EXIT; \
	target/boot-host/stone-probe-image pack "$<" "$$tmp/probe.img"; \
	target/boot-host/stone-probe-image check "$<" "$$tmp/probe.img"; \
	mv "$$tmp/probe.img" "$@"

.PHONY: test-boot-trees
test-boot-trees: target/boot-host/boot-tree-tests
	$<

target/boot-host/boot-tree-tests: tests/boot_tree_tests.adb ada/boot/boot_trees.ads ada/boot/boot_trees.adb
	mkdir -p target/boot-tree-tests $(@D)
	cd target/boot-tree-tests && $(ADA_GNATMAKE) -q -gnat2022 -gnata -O2 -I../../ada/boot ../../tests/boot_tree_tests.adb -o ../boot-host/boot-tree-tests

.PHONY: native-image
native-image: build target/boot-host/stone-boot-image
	@set -eu; tmp=$$(mktemp -d "$(GUEST)/package.XXXXXX"); trap 'rm -rf "$$tmp"' EXIT; \
		target/boot-host/stone-boot-image pack "$(GUEST)/Image" "$$tmp/boot.img"; \
		target/boot-host/stone-boot-image check "$(GUEST)/Image" "$$tmp/boot.img"; \
		mv "$$tmp/boot.img" "$(GUEST)/stone-boot-v4.img"

target/boot-host/stone-boot-image: target/boot-host/stone-probe-image
	ln -sfn stone-probe-image $@

.PHONY: test-native-drivers
test-native-drivers: target/native-tests/native-driver-tests
	$<

target/native-tests/native-driver-tests: tests/native_driver_tests.adb $(wildcard ada/kernel/geni_uart.* ada/boot/native_memory.* ada/boot/native_boards.ads)
	mkdir -p $(@D)
	cd $(@D) && $(ADA_GNATMAKE) -q -gnat2022 -gnata -O2 -I../../ada/kernel -I../../ada/boot ../../tests/native_driver_tests.adb -o native-driver-tests
