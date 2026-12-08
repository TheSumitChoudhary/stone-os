"""Observe guest HTTP requests and compare whole disks before and after rejected updates."""

from pathlib import Path
import socket
import subprocess
import tempfile
import unittest

from test_publisher import PUBLISHER
from update_feed import MANIFEST_PATH, blob_path, publish, response, split_bundle, test_server


class OnlineTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.disk = self.work / "guest.img"
        self.fixture = self.work / "fixture.img"
        for disk in (self.disk, self.fixture):
            subprocess.run([PUBLISHER, "disk", disk], check=True)
        self.blank = self.disk.read_bytes()
        self.bundle = self.guest.stage(self.fixture, 7, "Network release")
        self.manifest, self.raw = split_bundle(self.bundle)
        self.blob_url = blob_path(self.raw)

    def get(self, replies, commands="update {port}\nshutdown\n", readonly=False):
        def respond(path):
            if callable(replies):
                return replies(path)
            return replies.get(path, (404, [], b""))

        with test_server(respond) as (port, requests):
            lines = self.guest.boot(self.disk, commands.format(port=port).encode(), readonly=readonly)
        return lines, requests

    def good(self):
        return {MANIFEST_PATH: response(self.manifest), self.blob_url: response(self.raw)}

    def test_running_guest_downloads_installs_rechecks_and_cold_boots(self):
        lines, requests = self.get(self.good(), "update 10.0.2.2:{port}\nupdate {port}\nshutdown\n")
        self.assertEqual(requests, [MANIFEST_PATH, self.blob_url, MANIFEST_PATH])
        self.assertEqual(lines.count("updates: installed signed motd generation 7"), 1)
        self.assertIn("updates: generation already active or older", lines)
        self.assertIn("active motd [7]: Network release", self.guest.boot(self.disk))
        self.assertEqual(self.disk.read_bytes(), self.blank[:1024] + self.bundle + self.blank[1536:])

    def test_rejected_manifests_never_trigger_a_blob_request(self):
        other = self.guest.stage(self.fixture, 8, "Untrusted signer", self.guest.other)
        wrong_release, _ = split_bundle(other)
        cases = {"wrong release signer": wrong_release}
        for label, start, end in [
            ("wrong channel", 0, 1),
            ("generation", 32, 33),
            ("digest", 40, 41),
            ("release signature", 72, 136),
            ("test signature", 136, 200),
        ]:
            broken = bytearray(self.manifest)
            broken[start:end] = bytes(b ^ 255 for b in broken[start:end])
            cases[label] = broken
        # Swap in a genuine qualification signature for a different passing component.
        second = self.guest.stage(self.fixture, 8, "Another passing component")
        cases["unrelated passing tests"] = self.manifest[:136] + split_bundle(second)[0][136:]
        cases["release approval only"] = self.manifest[:136] + bytes(64)
        for label, manifest in cases.items():
            with self.subTest(label=label):
                lines, requests = self.get({MANIFEST_PATH: response(manifest)})
                self.assertIn("updates: release or test signature rejected", lines)
                self.assertEqual(requests, [MANIFEST_PATH])
                self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_online_recovery_from_conflicting_approved_slots(self):
        second = self.guest.stage(self.fixture, 7, "Another signed release")
        before = self.blank[:1024] + self.bundle + second + self.blank[2048:]
        self.disk.write_bytes(before)
        lines, requests = self.get(self.good())
        self.assertEqual(requests, [MANIFEST_PATH])
        self.assertIn("updates: generation already active or older", lines)
        self.assertIn("active motd [0]: Stone OS development", lines)
        self.assertEqual(self.disk.read_bytes(), before)
        next_bundle = self.guest.stage(self.fixture, 8, "Recovered")
        manifest, raw = split_bundle(next_bundle)
        lines, requests = self.get({MANIFEST_PATH: response(manifest), blob_path(raw): response(raw)})
        self.assertEqual(requests, [MANIFEST_PATH, blob_path(raw)])
        self.assertIn("updates: installed signed motd generation 8", lines)
        self.assertIn("active motd [8]: Recovered", self.guest.boot(self.disk, network=False))

    def test_older_manifest_is_rejected_before_blob_download(self):
        self.get(self.good())
        before = self.disk.read_bytes()
        older = self.guest.stage(self.fixture, 6, "Previously approved")
        lines, requests = self.get({MANIFEST_PATH: response(split_bundle(older)[0])})
        self.assertIn("updates: generation already active or older", lines)
        self.assertEqual(requests, [MANIFEST_PATH])
        self.assertEqual(self.disk.read_bytes(), before)

    def test_mismatched_and_modified_payloads_leave_disk_intact(self):
        other = self.guest.stage(self.fixture, 8, "Also signed")
        changed = bytearray(self.raw)
        changed[42] ^= 1
        for body in [changed, split_bundle(other)[1], bytes(512)]:
            with self.subTest(prefix=body[32:40]):
                replies = self.good()
                replies[self.blob_url] = response(body)
                lines, requests = self.get(replies)
                self.assertEqual(requests, [MANIFEST_PATH, self.blob_url])
                self.assertIn("updates: downloaded component rejected", lines)
                self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_http_framing_errors_and_redirects_preserve_installed_release(self):
        self.get(self.good())
        before = self.disk.read_bytes()
        newer = self.guest.stage(self.fixture, 8, "Release eight")
        manifest, raw = split_bundle(newer)
        for label, bad in [
            ("redirect", (302, [("Location", "/elsewhere")], b"")),
            ("missing", (404, [], b"")),
            ("short", (200, [("Content-Length", "512")], raw[:511])),
            ("extra", (200, [("Content-Length", "512")], raw + b"x")),
            ("oversized", response(bytes(3072))),
            ("duplicate length", (200, [("Content-Length", "512")] * 2, raw)),
            ("chunked", (200, [("Transfer-Encoding", "chunked"), ("Content-Length", "512")], raw)),
            ("no length", (200, [], raw)),
        ]:
            with self.subTest(label=label):
                lines, requests = self.get({MANIFEST_PATH: response(manifest), blob_path(raw): bad})
                self.assertEqual(requests, [MANIFEST_PATH, blob_path(raw)])
                self.assertIn("active motd [7]: Network release", lines)
                self.assertFalse(any(x.startswith("updates: installed") for x in lines))
                self.assertEqual(self.disk.read_bytes(), before)

    def test_failed_transfer_can_retry_in_the_same_running_guest(self):
        seen = []

        def respond(path):
            if path == MANIFEST_PATH:
                return response(self.manifest)
            seen.append(path)
            return (503, [], b"") if len(seen) == 1 else response(self.raw)

        lines, requests = self.get(respond, "update {port}\nstatus\nupdate {port}\nshutdown\n")
        self.assertEqual(requests, [MANIFEST_PATH, self.blob_url] * 2)
        self.assertIn("updates: feed HTTP status is not 200", lines)
        self.assertIn("updates: installed signed motd generation 7", lines)

    def test_offline_paths_and_boot_reject_a_release_signature_alone(self):
        data = bytearray(self.blank)
        data[512:1024] = self.raw
        data[1024:1536] = self.raw
        self.disk.write_bytes(data)
        lines = self.guest.boot(self.disk, b"update staged\nstatus\nshutdown\n")
        self.assertIn("updates: rejected invalid package", lines)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 3)
        self.assertEqual(self.disk.read_bytes(), data)

    def test_online_install_on_read_only_disk_preserves_previous_state(self):
        lines, requests = self.get(self.good(), readonly=True)
        self.assertEqual(requests, [MANIFEST_PATH, self.blob_url])
        self.assertIn("updates: component write", lines)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_unavailable_server_returns_control_to_the_shell(self):
        with socket.socket() as bound:
            bound.bind(("127.0.0.1", 0))
            port = bound.getsockname()[1]
            lines = self.guest.boot(self.disk, f"update {port}\nstatus\nshutdown\n".encode())
        self.assertTrue(
            any(
                line in ("updates: feed unavailable", "updates: feed request timed out")
                for line in lines
            ),
            lines,
        )
        self.assertIn("stone> status", lines)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_publishing_is_idempotent_and_cannot_move_channel_backwards(self):
        folder = self.work / "feed"
        publish(folder, self.bundle)
        publish(folder, self.bundle)
        older = self.guest.stage(self.fixture, 6, "Old")
        same = self.guest.stage(self.fixture, 7, "Different")
        for invalid in [older, same]:
            with self.assertRaisesRegex(ValueError, "generation must increase"):
                publish(folder, invalid)
        self.assertEqual((folder / "channel.manifest").read_bytes(), self.manifest)
        self.assertEqual((folder / self.blob_url[1:]).read_bytes(), self.raw)
        self.assertEqual(len(list((folder / "blobs").iterdir())), 1)

    def test_stalled_blob_times_out_and_returns_to_the_shell(self):
        from threading import Event

        finish = Event()

        def serve(path):
            if path == MANIFEST_PATH:
                return response(self.manifest)
            finish.wait(9)
            return response(self.raw)

        try:
            lines, requests = self.get(serve, "update {port}\nstatus\nshutdown\n")
        finally:
            finish.set()
        self.assertEqual(requests, [MANIFEST_PATH, self.blob_url])
        self.assertIn("updates: feed request timed out", lines)
        self.assertIn("stone> status", lines)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_corrupt_stored_test_receipt_falls_back_and_online_retry_repairs(self):
        self.get(self.good())
        newer = self.guest.stage(self.fixture, 8, "Next")
        m, raw = split_bundle(newer)
        replies = {MANIFEST_PATH: response(m), blob_path(raw): response(raw)}
        self.get(replies)
        data = bytearray(self.disk.read_bytes())
        data[1536 + 208 + 136] ^= 1
        self.disk.write_bytes(data)
        self.assertIn("active motd [7]: Network release", self.guest.boot(self.disk))
        lines, requests = self.get(replies)
        self.assertEqual(requests, [MANIFEST_PATH, blob_path(raw)])
        self.assertIn("active motd [8]: Next", lines)

    def test_network_failure_never_installs_an_unrelated_staged_candidate(self):
        self.guest.stage(self.disk, 10, "Offline candidate")
        before = self.disk.read_bytes()
        lines, requests = self.get({MANIFEST_PATH: response(bytes(200))})
        self.assertEqual(requests, [MANIFEST_PATH])
        self.assertIn("updates: release or test signature rejected", lines)
        self.assertEqual(self.disk.read_bytes(), before)

    def test_rust_reference_release_downloads_and_cold_boots_in_ada(self):
        import json
        from build_ada_guest import build
        from guest_console import ROOT, boot
        from update_feed import serve_bundle

        vector = json.loads((ROOT / "tests/fixtures/rust-reference.json").read_text())
        release, qa = self.work / "release.pub", self.work / "qa.pub"
        release.write_bytes(bytes.fromhex(vector["release_public"]))
        qa.write_bytes(bytes.fromhex(vector["test_public"]))
        target = self.work / "reference-guest"
        build(target, release, qa)
        bundle = bytes.fromhex(vector["qualified"])
        _, raw = split_bundle(bundle)
        expected = f"active motd [{vector['generation']}]: {vector['message']}"
        with serve_bundle(bundle) as (port, requests):
            lines = boot(
                target / "stone-kernel",
                target / "stone-init",
                self.disk,
                f"update {port}\nshutdown\n".encode(),
            )
        self.assertEqual(requests, [MANIFEST_PATH, blob_path(raw)])
        self.assertIn(expected, lines)
        self.assertIn(expected, boot(target / "stone-kernel", target / "stone-init", self.disk))
