"""Drive the real serial shell and capture diagnostics, including on a timeout."""
import os
import argparse
from pathlib import Path
import selectors
import shutil
import signal
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def boot(kernel, init, disk, commands=b"shutdown\n", *, readonly=False, kill_after=None,
         fault=None, timeout=20, cpu=None, memory=None, network=True, disk_cache=None, disk_fault=None):
    args = [ROOT / "tools/run-guest", kernel, init, disk]
    if readonly:
        args.append("--read-only")
    env = dict(os.environ)
    for key, value in [("STONE_QEMU_CPU", cpu), ("STONE_QEMU_MEMORY", memory),
                       ("STONE_QEMU_DISK_CACHE", disk_cache), ("STONE_QEMU_DISK_FAULT", disk_fault)]:
        if value is not None:
            env[key] = value
    if not network:
        env["STONE_QEMU_NETWORK"] = "off"
    output = bytearray()
    deadline = time.monotonic() + timeout
    killed_at_marker = False
    with subprocess.Popen(args, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT) as proc:
        try:
            with selectors.DefaultSelector() as poll:
                poll.register(proc.stdout, selectors.EVENT_READ)
                while True:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0 or not poll.select(remaining):
                        raise AssertionError(f"Guest timeout after {timeout}s\n{output.decode(errors='replace')}")
                    chunk = os.read(proc.stdout.fileno(), 8192)
                    if not chunk:
                        break
                    output.extend(chunk)
                    if commands and b"\nstone> " in output:
                        proc.stdin.write(commands)
                        proc.stdin.flush()
                        commands = b""
                    if kill_after and kill_after in output and not killed_at_marker:
                        proc.kill()
                        killed_at_marker = True
            result = proc.wait(timeout=max(0.1, deadline - time.monotonic()))
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    lines = output.decode(errors="replace").replace("\r", "").splitlines()
    expected_exit = -signal.SIGKILL if kill_after else 0
    if result != expected_exit or (kill_after and not killed_at_marker):
        raise AssertionError(f"Guest exited {result}\n" + "\n".join(lines))
    faults = [line for line in lines if line.startswith("FAULT ")]
    if fault:
        if len(faults) != 1 or not faults[0].startswith(fault + " pc="):
            raise AssertionError(lines)
    elif faults:
        raise AssertionError(lines)
    if any(line.startswith(("PANIC ", "init: panic")) for line in lines):
        raise AssertionError(lines)
    for marker in ["Stone OS | AArch64 QEMU virt | Ada kernel EL1", "kernel: first syscall from EL0"]:
        if marker not in lines:
            raise AssertionError(lines)
    if not (kill_after or fault) and (not lines or lines[-1] != "kernel: shutdown"):
        raise AssertionError(lines)
    return lines


def verify_update(kernel, init, disk, generation, message):
    """Apply the staged package to a copy, remove staging, then verify a cold boot."""
    active = f"active motd [{generation}]: {message}"
    installed = f"updates: installed signed motd generation {generation}"
    with tempfile.TemporaryDirectory(prefix="stone-reboot-") as name:
        copy = Path(name) / "components.img"
        shutil.copyfile(disk, copy)
        applied = boot(kernel, init, copy, b"update staged\nshutdown\n")
        if installed not in applied or active not in applied:
            raise AssertionError("Update did not activate\n" + "\n".join(applied))
        with copy.open("r+b") as store:
            store.seek(512)
            store.write(bytes(512))
        rebooted = boot(kernel, init, copy)
        if active not in rebooted:
            raise AssertionError("Update did not persist\n" + "\n".join(rebooted))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=verify_update.__doc__)
    for name in ["kernel", "init", "disk"]:
        parser.add_argument(name, type=Path)
    parser.add_argument("generation", type=int)
    parser.add_argument("message")
    args = parser.parse_args()
    verify_update(args.kernel, args.init, args.disk, args.generation, args.message)
    print("PASS staged release package activated and survived a cold boot")
