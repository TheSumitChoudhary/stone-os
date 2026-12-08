"""Build the freestanding Ada kernel, user-mode shell and isolation-test shell."""

import fcntl
import re
import subprocess
import sys
from pathlib import Path

from ada_deps import CC, FLAGS, ROOT


def build(dest, release_key, test_key):
    dest = dest.resolve()
    dest.mkdir(parents=True, exist_ok=True)
    with (dest / ".build.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        build_locked(dest, release_key, test_key)


def build_locked(dest, release_key, test_key):
    deps = ROOT / "target/ada-deps"
    root = ROOT / "ada"

    def run(*args):
        subprocess.run(args, cwd=dest, check=True)

    def obj(src, out=None, extra=()):
        out = out or src.stem
        flags = [f for f in FLAGS if src.suffix != ".adb" or f not in {"-ffreestanding", "-fno-builtin"}]
        run(CC, "-c", *flags, *extra, src, "-o", out + ".o")
        return out + ".o"

    common = [
        "-gnat2022",
        "-gnatec=" + str(root / "config/guest.adc"),
        *["-I" + str(p) for p in [root / "common", root / "kernel", root / "init", root / "boot", deps]],
    ]
    for p in [root / "common", root / "kernel", root / "init"]:
        for src in sorted(p.glob("*.adb")):
            obj(src, extra=common)
    # These units execute at the physical load address before translation is enabled.
    early_objects = []
    early_flags = [
        *common,
        "-fpie",
        "-mgeneral-regs-only",
        "-fno-jump-tables",
        "-fno-tree-switch-conversion",
        "-fvisibility=hidden",
    ]
    for unit in ["boot_trees", "native_boards", "native_profile", "native_memory"]:
        name = obj(root / "boot" / (unit + ".adb"), extra=early_flags)
        early_objects.append(name)
        relocations = subprocess.check_output(["aarch64-linux-gnu-readelf", "-rW", dest / name], text=True)
        if re.search(r"R_AARCH64_(?:ABS(?:16|32|64)\b|\w*GOT\w*)", relocations):
            raise ValueError(f"{name} requires an absolute pointer before virtual memory is active")
        symbols = subprocess.check_output(["aarch64-linux-gnu-nm", "-u", dest / name], text=True)
        # Runtime checks here must park locally while absolute kernel addresses are unavailable.
        checks = {line.split()[-1] for line in symbols.splitlines() if "__gnat_rcheck_" in line}
        if checks:
            run(
                "aarch64-linux-gnu-objcopy",
                *["--redefine-sym=" + sym + "=early" + sym for sym in sorted(checks)],
                name,
            )
    for file in ["native_entry", "entry", "cpu", "memory"]:
        obj(root / "arch" / (file + ".S"))
    for key in [release_key, test_key]:
        if len(key.read_bytes()) != 32:
            raise ValueError("invalid verification key")
    if release_key.read_bytes() == test_key.read_bytes():
        raise ValueError("distinct release and test keys required")
    keys = dest / "keys.S"
    keys.write_text(
        ".section .rodata\n"
        + "".join(
            f".global stone_{label}_key\nstone_{label}_key: .byte "
            + ",".join(str(b) for b in k.read_bytes())
            + "\n"
            for label, k in [("release", release_key), ("test", test_key)]
        )
    )
    obj(keys)
    # Map GNAT's range/overflow checks to a fail-stop handler. Runtime checks stay enabled.
    undefined = subprocess.check_output(["aarch64-linux-gnu-nm", "-u", *dest.glob("*.o")], text=True)
    traps = sorted({line.split()[-1] for line in undefined.splitlines() if "__gnat_rcheck_" in line})
    errors = dest / "checks.S"
    errors.write_text(
        ".text\n"
        + "".join(
            f'.section .text.{sym},"ax"\n.global {sym}\n{sym}: b '
            + ("stone_native_park" if sym.startswith("early") else "stone_panic")
            + "\n"
            for sym in traps
        )
    )
    obj(errors)

    def link(name, layout, objects):
        run(
            CC,
            "-nostdlib",
            "-static",
            "-no-pie",
            "-Wl,--build-id=none,--gc-sections",
            "-Wl,-T," + str(root / "arch" / layout),
            *objects,
            "-lgcc",
            "-o",
            name,
        )

    lib = str(deps / "libnetwork_crypto.a")
    link(
        "stone-kernel",
        "kernel.ld",
        [
            "native_entry.o",
            *early_objects,
            "entry.o",
            "board.o",
            "cpu.o",
            "os.o",
            "devices.o",
            "network.o",
            "stone_types.o",
            "components.o",
            "keys.o",
            "checks.o",
            "memory.o",
            lib,
        ],
    )
    # User-mode check failures request shutdown through the kernel.
    fail = dest / "user_panic.S"
    fail.write_text(".text\n.global stone_panic\nstone_panic: mov x0,#2\nsvc #0\nb .\n")
    obj(fail)
    for name, flags in [("stone-init", []), ("isolation-init", ["-DISOLATION_TEST"])]:
        obj(root / "arch/user.S", "user_entry", flags)
        link(name, "init.ld", ["user_entry.o", "shell.o", "checks.o", "memory.o", "user_panic.o"])

    # The Image reserves every byte mapped for the kernel and init, including
    # zero-filled user RAM. The normal firmware entry carries both executables.
    for name in ["stone-kernel", "stone-init"]:
        run("aarch64-linux-gnu-objcopy", "-O", "binary", name, name + ".bin")
    kernel = (dest / "stone-kernel.bin").read_bytes()
    init = (dest / "stone-init.bin").read_bytes()
    init_offset = 0x40400000 - 0x40080000
    effective_size = int.from_bytes(kernel[16:24], "little")
    if (
        kernel[64:72] != b"STONEKRN"
        or effective_size != 0x780000
        or len(kernel) > init_offset
        or len(init) > effective_size - init_offset
    ):
        raise ValueError("invalid native Image layout")
    image = bytearray(effective_size)
    image[: len(kernel)] = kernel
    image[init_offset : init_offset + len(init)] = init
    (dest / "Image.tmp").write_bytes(image)
    (dest / "Image.tmp").replace(dest / "Image")


if __name__ == "__main__":
    build(*(Path(v).resolve() for v in sys.argv[1:]))
