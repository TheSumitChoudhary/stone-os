"""Publish immutable component bytes before atomically switching the development channel."""

from contextlib import contextmanager
import fcntl
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
from functools import partial
from http.server import SimpleHTTPRequestHandler
import tempfile
from threading import Thread

MANIFEST_PATH = "/channel.manifest"


def blob_path(raw):
    return "/blobs/" + hashlib.sha256(raw).hexdigest()


def split_bundle(bundle):
    if len(bundle) != 512:
        raise ValueError("expected a 512-byte qualified component")
    manifest = bundle[208:408]
    raw = bundle[:208] + bytes(200) + bundle[408:]
    if hashlib.sha256(raw).digest() != manifest[40:72]:
        raise ValueError("component differs from the signed digest")
    return manifest, raw


def publish(folder, bundle):
    manifest, raw = split_bundle(bundle)
    folder.mkdir(parents=True, exist_ok=True)
    blobs = folder / "blobs"
    blobs.mkdir(exist_ok=True)
    current = folder / "channel.manifest"
    # A directory lock serializes concurrent publishers without exposing a lock file in the feed.
    fd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        if current.exists():
            old = current.read_bytes()
            if len(old) != len(manifest):
                raise ValueError("invalid current feed manifest")
            if old != manifest and int.from_bytes(old[32:40], "little") >= int.from_bytes(
                manifest[32:40], "little"
            ):
                raise ValueError("channel generation must increase")
        dest = folder / blob_path(raw)[1:]
        if dest.exists():
            if dest.read_bytes() != raw:
                raise ValueError("existing component differs from its digest")
        else:
            atomic_write(dest, raw)
        atomic_write(current, manifest)
    finally:
        os.close(fd)


def atomic_write(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        try:
            f.write(data)
            f.flush()
            os.fchmod(f.fileno(), 0o644)
            os.fsync(f.fileno())
            os.replace(tmp, path)
            fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)
        finally:
            tmp.unlink(missing_ok=True)


@contextmanager
def test_server(respond):
    """Serve only the test fixture's explicit routes on an ephemeral loopback port."""
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            status, headers, body = respond(self.path)
            self.send_response(status)
            for key, value in headers:
                self.send_header(key, value)
            try:
                self.end_headers()
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def log_message(self, *args):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
        thread.start()
        try:
            yield server.server_port, requests
        finally:
            server.shutdown()
            thread.join()


def response(body):
    return 200, [("Content-Length", str(len(body)))], body


def serve_bundle(bundle):
    manifest, raw = split_bundle(bundle)
    paths = {MANIFEST_PATH: response(manifest), blob_path(raw): response(raw)}
    return test_server(lambda path: paths.get(path, (404, [], b"")))


def network_trial(guest, disk, bundle, generation, message):
    _, raw = split_bundle(bundle)
    active = f"active motd [{generation}]: {message}"
    with serve_bundle(bundle) as (port, requests):
        applied = guest.boot(disk, f"update {port}\nshutdown\n".encode())
    if (
        requests != [MANIFEST_PATH, blob_path(raw)]
        or f"updates: installed signed motd generation {generation}" not in applied
        or active not in applied
    ):
        raise AssertionError("Update did not activate\n" + "\n".join(applied))
    if active not in guest.boot(disk):
        raise AssertionError("Downloaded component did not survive a cold boot")


@contextmanager
def disk_feed(folder, port):
    if not (folder / "channel.manifest").is_file():
        raise ValueError("publish a qualified component before starting the feed")

    class Handler(SimpleHTTPRequestHandler):
        def do_GET(self):
            digest = self.path.removeprefix("/blobs/")
            if self.path == MANIFEST_PATH or (
                self.path.startswith("/blobs/")
                and len(digest) == 64
                and all(c in "0123456789abcdef" for c in digest)
            ):
                super().do_GET()
            else:
                self.send_error(404)

        def do_HEAD(self):
            self.send_error(405)

    with ThreadingHTTPServer(("127.0.0.1", port), partial(Handler, directory=str(folder))) as srv:
        thread = Thread(target=srv.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        thread.start()
        try:
            yield srv.server_port
        finally:
            srv.shutdown()
            thread.join()
