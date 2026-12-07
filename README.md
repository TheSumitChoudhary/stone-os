# Stone OS

Stone OS is a native Rust operating system for AArch64. Its first target is QEMU. It boots a Rust kernel, starts a separate Rust shell in user mode, and lets you install a signed update from inside that shell.

The first updatable component is the message printed at startup. It is small enough to follow the whole release process, from testing a candidate to recovering the previous version after a damaged write.

## Boot it

On Linux, install rustup, a C linker, Make, Python 3 and QEMU's AArch64 system emulator. On Ubuntu 24.04 the system packages are `build-essential python3 qemu-system-arm`. Cargo uses the Rust version and bare-metal target pinned in this repository.

```sh
git clone https://github.com/TheSumitChoudhary/stone-os.git
cd stone-os
make run
```

At the `stone>` prompt, type `status` to see the active generation and its message. A fresh disk starts at generation 0. Type `shutdown` to return to Linux.

## Try a rolling component update

With the guest shut down, run these commands on the host after the first boot.

```sh
python3 tools/test_guest.py --promote 'Welcome to Stone OS' --generation 1 \
    --signing-key work/keys/dev.secret --out work/motd-1.stone
target/release/stone-release stage work/motd-1.stone work/components.img
make run
```

The first command runs the emulator tests, installs the candidate on a disposable disk and reboots it. Once those checks pass, it signs that same message and generation with your local development key. The second command places the package on the guest's disk.

At the prompt, type `update`. The running kernel checks the Ed25519 signature and generation, writes the inactive slot, flushes it and verifies the stored bytes.

```text
stone> update
updates: installed signed motd generation 1
active motd [1]: Welcome to Stone OS
```

Type `shutdown` and run `make run` again. Generation 1 is now the startup message. To try another update, choose a higher generation and a new output filename. Each local build creates its own development identity under `work/keys/` on first use. Keep `dev.secret` private.

## Run the tests

Run `make test` on Linux. Each run generates temporary keys and starts QEMU with disposable disks. A phone connection is unnecessary.

| Area | What the tests exercise |
| --- | --- |
| Signed package format | All supported message lengths, minimum and maximum generations, canonical encoding, unknown signers, individually modified bytes across a 512-byte record |
| Release tool | Concurrent and interrupted key creation, existing outputs, malformed inputs, staging writes limited to the candidate sector |
| Kernel and shell | User-mode startup, a protected kernel page, shell editing, long commands, read-only disks and unrecognized disk headers |
| Updates and recovery | Sixteen successive updates, replay rejection, torn writes at thirteen byte boundaries, loss of both slots, forced emulator termination after an acknowledged update, recovery on cold boot |
| Release qualification | Successful candidates are signed with the selected development key. A candidate rejected by the guest produces no release package. |

GitHub Actions runs the suite on x86-64 and Arm64 Linux hosts. Each job also stages the final signed package, installs it from the development shell and reboots with the staging sector cleared. The recovery cases model emulated storage. Physical Razr flash behavior still needs hardware tests. [GitHub Actions runs](https://github.com/TheSumitChoudhary/stone-os/actions/workflows/emulator.yml)

## Path to the Razr Fold

The hardware target is the US Motorola Razr Fold XT2651-2 (`blanc`). Stone OS currently runs in QEMU only. The existing Android-based RestlessOS installer and the owner's fold test belong to the separate [RestlessOS Razr Fold project](https://thesumitchoudhary.github.io/restlessos-blanc/).

Getting updates directly on the phone requires an authenticated network update service, signing-key rotation and trusted storage for release versions. Today the host delivers the candidate to the virtual disk. Restoring a whole older disk snapshot also restores its version history.

Boot-critical updates will need a verified boot path and a health check that can return to a working kernel and userspace. The first hardware milestone is a recoverable native boot on the XT2651-2, followed by display, hinge, touch, storage, radio and power-management support.
