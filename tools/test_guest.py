"""Exercise the real guest and its persistent update slots on isolated, disposable QEMU disks."""
import argparse
import os
from pathlib import Path
import selectors
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
TARGET = "aarch64-unknown-none"
PUBLISHER = ROOT / "target/release/stone-release"
QA_TARGET = ROOT / "target" / "guest-qa"
GUEST = QA_TARGET / TARGET / "release"


def run(*args, env=None):
    subprocess.run(args, cwd=ROOT, env=env, check=True)


def boot(disk, expected, commands=b"update\nshutdown\n", init=None):
    args = [ROOT / "tools/run-guest", GUEST / "stone-kernel", init or GUEST / "stone-init", disk]
    proc = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.PIPE)
    output = bytearray()
    deadline = time.monotonic() + 18
    try:
        with selectors.DefaultSelector() as poll:
            poll.register(proc.stdout, selectors.EVENT_READ)
            while time.monotonic() < deadline:
                if not poll.select(max(0, deadline - time.monotonic())):
                    break
                chunk = os.read(proc.stdout.fileno(), 8192)
                if not chunk:
                    break
                output.extend(chunk)
                if commands and b"stone> " in output:
                    proc.stdin.write(commands)
                    proc.stdin.flush()
                    commands = b""
        transcript = output.decode(errors="replace").replace("\r", "")
        if proc.wait(timeout=2) != 0 or any(line not in transcript for line in expected) or "PANIC" in transcript:
            raise RuntimeError(transcript)
        if "FAULT " in transcript and not any("FAULT " in line for line in expected):
            raise RuntimeError(transcript)
        return transcript
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--promote", metavar="MESSAGE", help="qualify this printable message before signing it")
    parser.add_argument("--generation", type=int)
    parser.add_argument("--signing-key", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    options = [args.promote, args.generation, args.signing_key, args.out]
    if any(x is not None for x in options) and not all(x is not None for x in options):
        parser.error("promotion requires --promote, --generation, --signing-key and --out")
    run("cargo", "build", "--release", "--locked", "-p", "stone-release")
    with tempfile.TemporaryDirectory() as name:
        work = Path(name)
        keys, other, disk = work / "keys", work / "untrusted", work / "components.img"
        run(PUBLISHER, "keygen", keys)
        run(PUBLISHER, "keygen", other)
        run(PUBLISHER, "disk", disk)
        env = {**os.environ, "STONE_VERIFY_KEY": str(keys / "dev.pub")}
        build = ["cargo", "build", "--release", "--locked", "--target", TARGET, "--target-dir", QA_TARGET]
        run(*build, "-p", "stone-kernel", "-p", "stone-init", env=env)

        def package(n, text, signing=keys):
            dest = work / (text.replace(" ", "-") + ".component")
            run(PUBLISHER, "pack", signing / "dev.secret", str(n), text, dest)
            return dest

        def stage(record):
            run(PUBLISHER, "stage", record, disk)

        def expect(label, *lines, commands=b"update\nshutdown\n", init=None):
            transcript = boot(disk, ["Stone OS | AArch64 QEMU virt | Rust kernel EL1",
                                     "kernel: first syscall from EL0", *lines], commands, init)
            print("PASS", label, flush=True)
            return transcript

        expect("native EL1 kernel and separate EL0 init", "active motd [0]")
        first = package(1, "First tested message")
        stage(first)
        before_apply = expect("status leaves a staged candidate pending", "active motd [0]",
                              commands=b"status\nshutdown\n")
        if "installed signed" in before_apply or "active motd [1]" in before_apply:
            raise RuntimeError(before_apply)
        transcript = expect("signed component installed in guest", "installed signed motd generation 1",
                            "active motd [1]: First tested message", "generation already active or older",
                            commands=b"update\nstatus\nupdate\nshutdown\n")
        print(transcript.strip())
        stage(package(2, "Second tested message"))
        expect("second signed generation promoted", "installed signed motd generation 2", "active motd [2]")
        empty = work / "empty.component"
        empty.write_bytes(bytes(512))
        stage(empty)
        expect("active generation survives a reboot without a staged package", "active motd [2]: Second tested message")
        good_slots = disk.read_bytes()[1024:2048]

        bad = package(3, "Tamper test")
        record = bytearray(bad.read_bytes())
        record[42] ^= 1
        bad.write_bytes(record)
        stage(bad)
        expect("tampered content rejected", "rejected invalid package", "active motd [2]")
        stage(package(3, "Wrong signing key", other))
        expect("untrusted signing key rejected", "rejected invalid package", "active motd [2]")
        stage(first)
        expect("old signed generation rejected", "generation already active or older", "active motd [2]")
        if disk.read_bytes()[1024:2048] != good_slots:
            raise RuntimeError("A rejected candidate modified an installed slot")

        # Simulate a torn write into the newest slot. The other signed generation remains valid.
        stage(empty)
        with disk.open("r+b") as f:
            f.seek(3 * 512 + 42)
            f.write(b"!")
        expect("damaged newest slot falls back to previous signed generation", "active motd [1]: First tested message")
        run(*build, "-p", "stone-init", "--features", "isolation-test", env=env)
        probe = work / "isolation-init.elf"
        shutil.copy2(GUEST / "stone-init", probe)
        run(*build, "-p", "stone-init", env=env)
        expect("EL0 cannot read a kernel page", "FAULT ec=0x24 status=0xe addr=0x40080000", commands=b"", init=probe)
        if args.promote is not None:
            candidate = work / "candidate.component"
            candidate_disk = work / "candidate.img"
            run(PUBLISHER, "disk", candidate_disk)
            run(PUBLISHER, "pack", keys / "dev.secret", str(args.generation), args.promote, candidate)
            run(PUBLISHER, "stage", candidate, candidate_disk)
            active = f"active motd [{args.generation}]: {args.promote}"
            boot(candidate_disk, [f"installed signed motd generation {args.generation}", active])
            run(PUBLISHER, "stage", empty, candidate_disk)
            boot(candidate_disk, [active])
            # The destination signing key is only used after the same generation and content boot twice.
            run(PUBLISHER, "pack", args.signing_key.resolve(), str(args.generation), args.promote, args.out.resolve())
            print("PASS candidate installed and survived reboot; signed the qualified development package")


if __name__ == "__main__":
    main()
