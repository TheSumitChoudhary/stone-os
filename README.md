# Stone OS

Stone OS is a native Ada operating system intended for multiple devices. We chose Ada because we treat device reliability as mission-critical. Our first release checks focus on preserving a working system through updates, interruptions and recovery. A single AArch64 boot image contains the Ada kernel and its user-mode shell. On QEMU the shell downloads tested, signed components. The Motorola Razr Fold port uses the same kernel and shell and adds a Qualcomm serial driver. A native boot on the handset is still unverified.

The first updatable component is the message printed at startup. It is small enough to follow the whole release process, from testing a candidate to recovering the previous version after a damaged write.

## What ships on a phone

The planned phone installation includes only the essentials and one marketplace app. You should be able to set up and unlock the phone, make and receive calls, manage contacts, send and receive texts, connect to a network, use accessibility settings, and update or recover the system.

Developers will be able to upload their apps to the marketplace. Users will choose which apps to install, update or remove. Marketplace uploads will have no authority to replace an OS component. The marketplace and phone interface are planned features. The current build provides the serial shell and signed startup-message updates on QEMU.

Our language rule is to write Stone OS and its tools in Ada wherever technically possible. This includes the planned marketplace app and developer upload service. We intend to use SPARK to prove critical rules such as requiring both release and test signatures before the updater can write a component to storage. The [implementation details](#implementation) identify the code that still uses other languages.

## Boot it

On x86-64 Ubuntu 24.04, install the native and AArch64 Ada compilers, development headers and emulator.

```sh
sudo apt-get update
sudo apt-get install gnat gcc-aarch64-linux-gnu gnat-13-aarch64-linux-gnu libc6-dev-arm64-cross libsodium-dev make python3 qemu-system-arm
```

On Arm64 Ubuntu, the native GNAT compiler also builds the guest. Install `gnat libsodium-dev make python3 qemu-system-arm`. The first build downloads checksum-pinned lwIP and libsodium sources to build the freestanding guest libraries.

```sh
git clone https://github.com/TheSumitChoudhary/stone-os.git
cd stone-os
make run
```

At the `stone>` prompt, type `help` to list commands or `status` to see the active generation and its message. A fresh disk starts at generation 0. Type `shutdown` to return to Linux.

## Download an update from inside Stone OS

On the host, run `make build` and publish the first component to your development feed. These commands assume a fresh checkout.

```sh
python3 tools/test_guest.py --promote 'Welcome to Stone OS' --generation 1 \
    --signing-key work/keys/dev.secret --test-key work/qa/dev.secret \
    --out work/qualified-1.stone --feed work/feed
make serve
```

In another terminal run `make run`. At the Stone OS prompt, type `update`. The guest uses its own virtio Ethernet driver and TCP/IP stack to fetch the manifest, verify both Ed25519 signatures and request the component by its SHA-256 digest. It verifies the downloaded bytes before writing the inactive slot. Type `status` to see the active version.

```text
stone> update
updates: release and test signatures verified for generation 1
updates: installed signed motd generation 1
active motd [1]: Welcome to Stone OS
```

To publish while the guest is running, repeat the promotion command with a higher generation, a new message and a fresh output filename. Type `update` again in the same guest. After `shutdown` and `make run`, the installed message is available offline.

The default QEMU feed is the host's loopback service on port 8080. `update 9090` selects another port. `update 192.0.2.10:8080` selects an IPv4 endpoint. The client supports bounded HTTP/1.0 transfers with a content length. The signatures authenticate the release and its test approval. HTTP traffic is visible to the network.

## What qualifies a release

The release key signs the component and its manifest description. The promotion command runs the regression suite, downloads the exact candidate into a disposable guest, installs it and verifies a cold boot. A separate test key then signs the release note for those exact bytes. The manifest identifies the QEMU development channel, startup-message component, test policy, generation and digest.

The guest pins both public keys and requires different signers. It checks both signatures before requesting the component, verifies the digest and package signature on arrival, and rechecks the stored approvals at boot. The test signature is a statement from the holder of the test key. In this local development setup the builder holds both private keys. Serve only `work/feed` and keep `work/keys` and `work/qa` private.

Disks created before dual signing retain their layout. The updated kernel uses the built-in message until it finds a component with both approvals. `update staged` accepts an offline qualified bundle under the same policy.

## Run the tests

Run `make test` on Linux. Each run generates temporary keys and starts QEMU with disposable disks. A phone connection is unnecessary.

| Area | What the tests exercise |
| --- | --- |
| Signed package format | All supported message lengths, minimum and maximum generations, canonical encoding, unknown signers, individually modified bytes across a 512-byte record |
| Release tool | Concurrent and interrupted key creation, existing outputs, malformed inputs, staging writes limited to the candidate sector |
| Kernel and shell | User-mode startup, a protected kernel page, shell editing, long commands, read-only disks and unrecognized disk headers |
| Updates and recovery | Sixteen successive updates, replay rejection, torn writes at all 513 byte boundaries in an update sector, loss of both slots, forced emulator termination after an acknowledged update, recovery on cold boot |
| Everyday use | First-boot help, typing and cancellation, operation without a network adapter, two live updates in one session and ten offline cold boots. A signed update runs on three emulated CPU and memory configurations. |
| Release qualification | Successful candidates are signed with the selected development key. A candidate rejected by the guest produces no release package. |

GitHub Actions runs the suite on x86-64 and Arm64 Linux hosts. Each job also serves the published feed, downloads the final component in the development guest and reboots with the feed offline. The recovery cases model emulated storage. Physical flash behavior needs separate tests on each supported model. [GitHub Actions runs](https://github.com/TheSumitChoudhary/stone-os/actions/workflows/emulator.yml)

## Implementation

The EL1 kernel, EL0 shell, virtio block and Ethernet drivers, HTTP client, update policy and Linux signing utility are written in Ada. AArch64 assembly handles reset, exception entry, privilege changes and a few freestanding runtime primitives. The guest links lwIP for TCP/IP and libsodium for Ed25519 and SHA-256. Python drives the build, emulator tests and development feed.

The Ada implementation uses the signed component, manifest and disk formats from the [Rust reference revision](https://github.com/TheSumitChoudhary/stone-os/tree/871a2bfef218dd202f4013feda39da94a13fa822). Both implementations have downloaded and booted components produced by the other. The test suite keeps a signed reference fixture and its two public keys so this compatibility check runs without the old toolchain.

## Device support and reliability

The US Motorola Razr Fold XT2651-2 (`blanc`) is the first phone port in development. Stone OS device support is qualified per board and model. The current tested target is QEMU `virt` with emulated Cortex-A53, Cortex-A57 and Cortex-A72 processors. The existing Android-based RestlessOS installer and the owner's fold test belong to the separate [RestlessOS Razr Fold project](https://thesumitchoudhary.github.io/restlessos-blanc/).

The direct update client currently runs on emulated Ethernet. A production phone channel still needs hardware networking, protected signing roles, key rotation, freshness checks and trusted version storage. Restoring a whole older disk snapshot also restores its version history.

Build the kernel and its embedded userspace with `make native-image`. With the Razr factory device tree, the kernel selects the Qualcomm console and firmware power-off service. An automated test boots the image at a second physical address, exercises the serial driver with modeled registers, runs shell commands and powers off through emulated firmware. Physical boot, recovery and everyday phone functions still need handset testing. [Native image and hardware coverage](docs/native-boot.md)

Boot-critical updates will need a verified boot path and a health check that can return to a working kernel and userspace. The first milestone for each hardware port is a recoverable native boot, followed by qualification of the input, display, storage, connectivity and power features that device provides. [Everyday device acceptance cases](docs/everyday-device-tests.md)
