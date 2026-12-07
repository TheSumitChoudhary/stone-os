"""Serve a qualified local feed or check it from a real Stone OS development kernel."""

import argparse
from pathlib import Path
import shutil
from threading import Event
import tempfile

from guest_console import boot
from update_feed import disk_feed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    serve = commands.add_parser("serve")
    serve.add_argument("feed", type=Path)
    serve.add_argument("--port", type=int, default=8080)
    check = commands.add_parser("check")
    for name in ["feed", "kernel", "init", "disk"]:
        check.add_argument(name, type=Path)
    check.add_argument("generation", type=int)
    check.add_argument("message")
    args = parser.parse_args()
    if args.command == "serve":
        with disk_feed(args.feed, args.port) as port:
            print(f"Stone OS development feed listening on 127.0.0.1:{port}", flush=True)
            try:
                Event().wait()
            except KeyboardInterrupt:
                pass
        return
    with tempfile.TemporaryDirectory() as name:
        disk = Path(name) / "disk"
        shutil.copyfile(args.disk, disk)
        with disk_feed(args.feed, 0) as port:
            lines = boot(args.kernel, args.init, disk, f"update {port}\nshutdown\n".encode())
        active = f"active motd [{args.generation}]: {args.message}"
        if (
            f"updates: installed signed motd generation {args.generation}" not in lines
            or active not in lines
        ):
            raise AssertionError(lines)
        if active not in boot(args.kernel, args.init, disk, network=False):
            raise AssertionError("installed component did not persist after the feed went offline")
        print("\n".join(lines))
        print("PASS downloaded from the published feed and cold booted offline")


if __name__ == "__main__":
    main()
