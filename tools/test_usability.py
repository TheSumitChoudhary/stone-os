"""Everyday user workflows, exercised at the serial prompt on disposable emulated devices."""

from pathlib import Path
import subprocess
import tempfile
from threading import Event
import unittest

from test_publisher import PUBLISHER
from update_feed import MANIFEST_PATH, blob_path, response, serve_bundle, split_bundle, test_server


class UsabilityTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="stone-daily-use-")
        self.addCleanup(temp.cleanup)
        self.disk = Path(temp.name) / "guest.img"
        self.fixture = Path(temp.name) / "builder.img"
        for disk in (self.disk, self.fixture):
            subprocess.run([PUBLISHER, "disk", disk], check=True)
        self.blank = self.disk.read_bytes()

    def shell(self, commands, **config):
        return self.guest.boot(self.disk, commands, **config)

    def test_first_boot_lists_help_and_help_explains_the_commands(self):
        lines = self.shell(b"help\nshutdown\n")
        self.assertTrue(any(line.startswith("Commands:") and "help" in line for line in lines))
        for guide in ["status", "update", "update staged", "shutdown"]:
            self.assertTrue(any(line.startswith(guide + " - ") for line in lines), guide)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_typo_shows_a_way_back_to_help_and_status(self):
        lines = self.shell(b"statuz\nhelp\nstatus\nshutdown\n")
        self.assertIn("Unknown command", lines)
        self.assertIn("Type help for available commands.", lines)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 2)

    def test_blank_lines_and_whitespace_have_no_side_effects(self):
        lines = self.shell(b"\n   \n\t \t\nstatus\nshutdown\n")
        self.assertNotIn("Unknown command", lines)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 2)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_pasted_crlf_submits_each_command_exactly_once(self):
        lines = self.shell(b"status\r\nstatus\r\nshutdown\r\n")
        self.assertEqual(sum(line.startswith("stone> ") for line in lines), 3)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 3)

    def test_case_spaces_and_tabs_in_commands(self):
        lines = self.shell(b"\tStaTuS  \r   UpDaTe\t  StAGed   \nSHUTDOWN\n")
        self.assertNotIn("Unknown command", lines)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 3)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_backspace_and_delete_visibly_correct_a_line(self):
        lines = self.shell(b"\x08\x7fstatxy\x08\x7fus\nshutdown\n")
        self.assertIn("stone> statxy\b \b\b \bus", lines)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 2)

    def test_cancel_discards_shutdown_and_a_pending_install(self):
        self.guest.stage(self.disk, 2, "Pending")
        before = self.disk.read_bytes()
        lines = self.shell(b"shutdown\x03status\nupdate staged\x03status\nshutdown\n")
        self.assertEqual(sum(line.endswith("^C") for line in lines), 2)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 3)
        self.assertEqual(self.disk.read_bytes(), before)

    def test_clear_line_discards_the_input_but_keeps_the_shell_usable(self):
        lines = self.shell(b"shutdown\x15status\nshutdown\n")
        self.assertNotIn("Unknown command", lines)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 2)

    def test_overlong_input_cannot_execute_a_valid_command_prefix(self):
        lines = self.shell(b"shutdown" + b" " * 80 + b"x\nstatus\nshutdown\n")
        self.assertIn("Input is too long. Type help for available commands.", lines)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 2)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_invalid_update_addresses_give_usage_and_return_to_prompt(self):
        bad = [b"0", b"65536", b"-1", b"a", b"10.0.2:80", b"10.0.2.256:80", b"127.0.0.1:"]
        commands = b"".join(b"update " + value + b"\n" for value in bad)
        lines = self.shell(commands + b"status\nshutdown\n")
        self.assertEqual(lines.count("Use update [port or IPv4:port]"), len(bad))
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_network_absent_still_allows_status_help_and_clean_shutdown(self):
        lines = self.shell(b"help\nupdate\nstatus\nshutdown\n", network=False)
        self.assertIn("updates: network unavailable", lines)
        self.assertEqual(lines.count("active motd [0]: Stone OS development"), 2)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_corrupt_storage_still_allows_help_and_shutdown(self):
        corrupt = b"?" + self.blank[1:]
        self.disk.write_bytes(corrupt)
        lines = self.shell(b"help\nstatus\nshutdown\n")
        self.assertIn("init: component storage unavailable", lines)
        self.assertTrue(any(line.startswith("shutdown - ") for line in lines))
        self.assertEqual(self.disk.read_bytes(), corrupt)

    def test_two_live_releases_and_an_offline_restart(self):
        releases = [self.guest.stage(self.fixture, i, f"Release {i}") for i in (14, 15)]
        offers = [split_bundle(bundle) for bundle in releases]
        manifests = iter(m for m, _ in offers)
        blobs = {blob_path(raw): raw for _, raw in offers}

        def answer(path):
            return response(next(manifests) if path == MANIFEST_PATH else blobs[path])

        with test_server(answer) as (port, requests):
            cmd = f"update {port}\nupdate {port}\nstatus\nshutdown\n".encode()
            lines = self.shell(cmd)
        self.assertEqual(
            requests, [path for _, raw in offers for path in (MANIFEST_PATH, blob_path(raw))]
        )
        for v in [14, 15]:
            self.assertIn(f"updates: installed signed motd generation {v}", lines)
        self.assertEqual(self.disk.read_bytes()[1024:2048], b"".join(releases))
        self.assertIn("active motd [15]: Release 15", self.shell(b"status\nshutdown\n", network=False))

    def test_reset_after_approval_before_payload_preserves_the_previous_release(self):
        old = self.guest.stage(self.fixture, 1, "Known good")
        new = self.guest.stage(self.fixture, 2, "Next release")
        with serve_bundle(old) as (port, _):
            self.assertIn(
                "active motd [1]: Known good", self.shell(f"update {port}\nshutdown\n".encode())
            )
        before = self.disk.read_bytes()
        manifest, raw = split_bundle(new)
        release_payload = Event()

        def answer(path):
            if path == MANIFEST_PATH:
                return response(manifest)
            if path == blob_path(raw) and release_payload.wait(timeout=20):
                return response(raw)
            return 503, [], b""

        with test_server(answer) as (port, requests):
            try:
                self.shell(
                    f"update {port}\n".encode(),
                    kill_after=b"updates: release and test signatures verified for generation 2\n",
                )
            finally:
                release_payload.set()
            self.assertEqual(requests[0], MANIFEST_PATH)
        self.assertEqual(self.disk.read_bytes(), before)
        self.assertIn("active motd [1]: Known good", self.shell(b"shutdown\n", network=False))
        with serve_bundle(new) as (port, _):
            self.assertIn(
                "active motd [2]: Next release", self.shell(f"update {port}\nshutdown\n".encode())
            )

    def test_repeated_cold_boot_preserves_approved_bytes_without_network(self):
        bundle = self.guest.stage(self.fixture, 5, "Persistent")
        with serve_bundle(bundle) as (port, _):
            self.assertIn(
                "active motd [5]: Persistent", self.shell(f"update {port}\nshutdown\n".encode())
            )
        before = self.disk.read_bytes()
        for cycle in range(10):
            with self.subTest(cycle=cycle + 1):
                lines = self.shell(b"status\nshutdown\n", network=False)
                self.assertEqual(lines.count("active motd [5]: Persistent"), 2)
                self.assertEqual(self.disk.read_bytes(), before)

    def test_guest_profiles_install_and_reboot_offline(self):
        bundle = self.guest.stage(self.fixture, 8, "Portable release")
        for cpu, memory in [("cortex-a53", "64M"), ("cortex-a57", "128M"), ("cortex-a72", "256M")]:
            with self.subTest(cpu=cpu, memory=memory):
                self.disk.write_bytes(self.blank)
                with serve_bundle(bundle) as (port, requests):
                    lines = self.shell(f"update {port}\nshutdown\n".encode(), cpu=cpu, memory=memory)
                self.assertEqual(requests, [MANIFEST_PATH, blob_path(split_bundle(bundle)[1])])
                self.assertIn("active motd [8]: Portable release", lines)
                self.assertIn(
                    "active motd [8]: Portable release",
                    self.shell(b"status\nshutdown\n", cpu=cpu, memory=memory, network=False),
                )
