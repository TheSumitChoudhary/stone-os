"""Build the freestanding Ada kernel, user-mode shell and isolation-test shell."""

from pathlib import Path
import subprocess
import sys
from ada_deps import ROOT, CC, FLAGS


def build(dest, release_key, test_key):
    dest = dest.resolve()
    dest.mkdir(parents=True, exist_ok=True)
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
        *["-I" + str(p) for p in [root / "common", root / "kernel", root / "init", deps]],
    ]
    for p in [root / "common", root / "kernel", root / "init"]:
        for src in sorted(p.glob("*.adb")):
            obj(src, extra=common)
    for file in ["entry", "cpu", "memory"]:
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
    errors.write_text(".text\n" + "".join(f".global {sym}\n{sym}: b stone_panic\n" for sym in traps))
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


if __name__ == "__main__":
    build(*(Path(v).resolve() for v in sys.argv[1:]))
