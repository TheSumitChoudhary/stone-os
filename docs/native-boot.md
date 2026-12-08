# Native phone bring-up

Stone OS boots a single AArch64 Image containing the kernel and the Ada shell. On the Razr Fold XT2651-2 port it selects the Qualcomm GENI debug UART from the firmware device tree. The connected handset exposes that same UART node under Android. An actual Stone OS boot on the handset remains unverified.

## Kernel image

Use the Linux build dependencies in the project README. From the repository root run

```sh
make native-image
target/boot-host/stone-boot-image check target/ada-guest/Image target/ada-guest/stone-boot-v4.img
make run
make test
```

`make run` boots the self-contained Image on QEMU. The additional Android v4 file contains that Image with an empty ramdisk and no vendor signature. It is a board development artifact. There is no general-use Razr installation release.

At firmware entry, Stone OS accepts EL1 or EL2 and constructs the memory mappings for the load address. The kernel maps four privileged device pages for the Motorola firmware's serial port. The shell runs at EL0 with separate code and data permissions. Its serial input and output go through kernel calls. The driver requires firmware-configured clocks, pins and FIFO mode. Unsupported console descriptions stop before peripheral access. The phone path offers no storage or network service yet.

The factory tree describes PSCI 1.0 over SMC at `/soc/psci`. On this path the shell's `shutdown` command requests firmware power-off. If the tree supplies no supported power-off interface, Stone OS reports that the CPU has halted and waits.

The test suite runs the same Image at a different physical address. The Qualcomm serial test models only register reads and writes. The processor runs the kernel, page tables, user shell and exception handlers, and QEMU handles the power-off call. Additional tests exercise incompatible firmware, busy hardware, transmit timeouts, FIFO lengths, faults and user memory isolation. The phone still needs an authorized native boot, a captured hardware result and a verified return to its working system.

## RAM handoff diagnostic

The smaller diagnostic identifies the root hardware family, records the result in RAM and waits. Build it separately with `make boot-probe`. Check its package with `target/boot-host/stone-probe-image check target/boot-probe/Image target/boot-probe/probe-boot-v4.img`.

The build produces a relocatable raw AArch64 Image and a kernel-only Android boot header v4 container. The checker compares the entire container against the specified reference Image, including the kernel bytes, zero padding and empty ramdisk. These are unsigned diagnostic artifacts. This comparison verifies packaging. It supplies no authentication, SKU authorization or permission to install an image.

For a device tree extracted from a vendor image, use `target/boot-host/stone-dtb BOARD.dtb` for the family or `target/boot-host/stone-dtb --board BOARD.dtb` for the kernel board profile. The Razr reference vendor tree identifies its SoC family as `qcom,alor`. A family identifier alone cannot distinguish a Razr from other models using the same chip. The probe performs no peripheral access for any classification. Its inputs assume the bootloader supplies accessible RAM containing the DTB as specified by the [AArch64 boot protocol](https://docs.kernel.org/arch/arm64/booting.html).

With one authorized USB device and Android platform tools on the host, `make phone-check` reads seven Android properties. It reports the device, SKU, platform, active slot and boot trust indicators. The command performs no reboot or partition writes. A zero exit means the expected identity and a consistent Android-reported trust state were observed. It does not qualify a phone for installation. The bootloader itself must be checked separately before a hardware trial.

## What the tests exercise

| Case | Observable result |
| --- | --- |
| Standard firmware handoff | The same binary enters Ada at EL1 and EL2 on QEMU virt. The RAM record contains the expected family and actual exception level. |
| Different physical placement | The binary starts at a different physical address on an emulated Raspberry Pi 3 and reports the missing device tree. |
| Firmware input | Truncation, oversized fields, overlapping sections, unknown tokens, conflicting compatibility entries and child-only matches have regression coverage. Seeded mutations exercise the bounds-checked Ada decoder. |
| Image identity | The packaging tool rejects an incorrect reference format and detects changes to the container header, payload or padding. An existing output is preserved. |
| Phone identity | Wrong models, adjacent SKUs, missing fields, unknown slots and contradictory trust properties produce a failed identification. |
| Conflicting approvals | If two different approved components share the highest generation on disk, the shell uses the built-in message. An equal-generation offer cannot write either slot. A higher approved generation repairs the conflict online or offline. |
| Storage durability | Missing flush support prevents any candidate write. Injected write, flush and readback errors never acknowledge an unconfirmed update. The cold-boot and retry test covers all 513 byte boundaries for a torn sector. A separate Ada test checks all 256 combinations of old and new 64-byte chunks. If a write reached disk before an I/O error, either the previous or the complete approved update can survive. |

For the first Razr bring-up run, the Ada packager produced a byte-for-byte match with AOSP mkbootimg v4, and the AOSP unpacker recovered the original Image. The diagnostic also ran in QEMU hosted on a physical XT2651-2. With the factory vendor DTB it reported Qualcomm Alor at EL2. Android remained the host throughout that run.

At offset 64 from the loaded Image, the diagnostic record contains the eight bytes `STONEABI`, a little-endian 32-bit classification and a little-endian 32-bit exception level. Classification values are 0 for invalid or absent input, 1 for another family, 2 for QEMU virt, 3 for Qualcomm Alor and 4 for an Ada run-time check failure. A pending result is 0xffffffff. The emulation tests read guest RAM through QEMU's monitor. Physical validation needs an independently observable result on the handset or a hardware debugger.

The phone release also needs tested display, touch, power, UFS storage, radio, connectivity, updates and app isolation. [Everyday device acceptance tests](everyday-device-tests.md)
