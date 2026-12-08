"""Test the Stone OS release tool and guest. Optionally qualify a new message before signing it."""
import argparse
import shutil
from pathlib import Path
import subprocess
import tempfile
import unittest

from guest_console import ROOT, boot
from test_boot import BootTests
from test_native import NativeTests
from test_network import OnlineTests
from test_usability import UsabilityTests
from update_feed import network_trial, publish, split_bundle
from test_publisher import PUBLISHER, PublisherTests

DEFAULT = "active motd [0]: Stone OS development"
INSTALL = "updates: installed signed motd generation "
OLD = "updates: generation already active or older"
REJECT = "updates: rejected invalid package"


def run(*args, env=None):
    subprocess.run(args, cwd=ROOT, env=env, check=True)


class Guest:
    def __init__(self, work, release_public=None):
        self.keys = work / "keys"
        self.other = work / "untrusted"
        self.qa = work / "test-identity"
        for folder in [self.keys, self.other, self.qa]:
            run(PUBLISHER, "keygen", folder)
        from build_ada_guest import build
        target = work / "guest"
        build(target, release_public or self.keys / "dev.pub", self.qa / "dev.pub")
        self.kernel = target / "stone-kernel"
        self.init = target / "stone-init"
        self.probe = target / "isolation-init"

    def boot(self, disk, commands=b"shutdown\n", **kwargs):
        return boot(self.kernel.with_name("Image"), "-", disk, commands, **kwargs)

    def stage(self, disk, generation, text, keys=None):
        with tempfile.TemporaryDirectory(dir=disk.parent) as name:
            work = Path(name)
            key = (keys or self.keys) / "dev.secret"
            raw, note = prepare(work, key, generation, text)
            package = sign_test_result(work / "qualified", self.qa / "dev.secret", key.with_name("dev.pub"), raw, note)
            run(PUBLISHER, "stage", package, disk)
            return package.read_bytes()



def sector(data, index, value):
    assert len(value) == 512
    offset = 512 * index
    return data[:offset] + value + data[offset + 512:]


class GuestTests(unittest.TestCase):
    guest: Guest

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="stone-disk-")
        self.addCleanup(tmp.cleanup)
        self.disk = Path(tmp.name) / "components.img"
        run(PUBLISHER, "disk", self.disk)
        self.blank = self.disk.read_bytes()

    def shell(self, commands=b"shutdown\n", **kwargs):
        return self.guest.boot(self.disk, commands, **kwargs)

    def install(self, version, text):
        record = self.guest.stage(self.disk, version, text)
        lines = self.shell(b"update staged\nshutdown\n")
        self.assertIn(INSTALL + str(version), lines)
        self.assertIn(f"active motd [{version}]: {text}", lines)
        return record

    def test_native_boot_and_empty_update(self):
        lines = self.shell(b"status\nupdate staged\nshutdown\n")
        self.assertEqual(lines.count(DEFAULT), 3)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_staging_and_status_do_not_activate(self):
        self.guest.stage(self.disk, 1, "pending")
        before = self.disk.read_bytes()
        lines = self.shell(b"status\nshutdown\n")
        self.assertEqual(lines.count(DEFAULT), 2)
        self.assertEqual(before, self.disk.read_bytes())

    def test_signed_update_duplicate_and_reboot(self):
        self.install(1, "First")
        self.disk.write_bytes(sector(self.disk.read_bytes(), 1, bytes(512)))
        self.assertIn("active motd [1]: First", self.shell())
        self.guest.stage(self.disk, 1, "Different payload same generation")
        before = self.disk.read_bytes()
        lines = self.shell(b"update staged\nupdate staged\nshutdown\n")
        self.assertEqual(lines.count(OLD), 2)
        self.assertEqual(lines.count("active motd [1]: First"), 3)
        self.assertEqual(self.disk.read_bytes(), before)

    def test_invalid_candidates_preserve_installed_bytes(self):
        self.install(2, "Good")
        self.guest.stage(self.disk, 1, "Old")
        older = self.disk.read_bytes()
        self.guest.stage(self.disk, 3, "Other signer", self.guest.other)
        other = self.disk.read_bytes()
        original = self.guest.stage(self.disk, 3, "New")
        before = self.disk.read_bytes()
        cases = [("older", older, OLD), ("untrusted", other, REJECT)]
        for byte in [0, 32, 40, 42, 447, 448, 511]:
            changed = bytearray(original)
            changed[byte] ^= 1
            cases.append((f"changed byte {byte}", sector(before, 1, changed), REJECT))
        for label, snapshot, message in cases:
            with self.subTest(case=label):
                self.disk.write_bytes(snapshot)
                lines = self.shell(b"update staged\nshutdown\n")
                self.assertIn(message, lines)
                self.assertEqual(lines.count("active motd [2]: Good"), 2)
                self.assertEqual(self.disk.read_bytes(), snapshot)

    def test_rolling_updates_alternate_slots_and_touch_no_other_sectors(self):
        for version in range(1, 17):
            text = f"Release {version}"
            record = self.guest.stage(self.disk, version, text)
            before = self.disk.read_bytes()
            lines = self.shell(b"update staged\nshutdown\n")
            self.assertIn(INSTALL + str(version), lines)
            self.assertEqual(self.disk.read_bytes(), sector(before, 2 + (version - 1) % 2, record))
        self.assertIn("active motd [16]: Release 16", self.shell())

    def test_torn_inactive_slot_recovers_and_retries(self):
        first = self.install(1, "First")
        self.install(2, "Second")
        new = self.guest.stage(self.disk, 3, "Third")
        before = self.disk.read_bytes()
        for cut in range(len(new) + 1):
            with self.subTest(bytes_written=cut):
                torn = new[:cut] + first[cut:]
                snapshot = sector(before, 2, torn)
                self.disk.write_bytes(snapshot)
                expected = "active motd [3]: Third" if torn == new else "active motd [2]: Second"
                self.assertIn(expected, self.shell())
                self.assertEqual(self.disk.read_bytes(), snapshot)
                self.assertIn("active motd [3]: Third", self.shell(b"update staged\nshutdown\n"))
                self.assertEqual(self.disk.read_bytes(), sector(before, 2, new))

    def test_damaged_active_and_both_damaged_then_repair(self):
        self.install(1, "First")
        self.install(2, "Second")
        broken = bytes([0xff]) * 512
        one_good = sector(self.disk.read_bytes(), 3, broken)
        self.disk.write_bytes(one_good)
        self.assertIn("active motd [1]: First", self.shell())
        self.disk.write_bytes(sector(one_good, 2, broken))
        self.assertIn(DEFAULT, self.shell())
        self.install(3, "Recovered")
        self.assertIn("active motd [3]: Recovered", self.shell())

    def test_power_cut_after_install_survives_a_cold_boot(self):
        self.guest.stage(self.disk, 1, "Durable")
        self.shell(b"update staged\n", kill_after=b"active motd [1]: Durable\nstone> ")
        self.assertIn("active motd [1]: Durable", self.shell())

    def test_read_only_disk_reports_write_failure_then_retries(self):
        self.install(1, "Old")
        self.guest.stage(self.disk, 2, "New")
        before = self.disk.read_bytes()
        lines = self.shell(b"update staged\nstatus\nshutdown\n", readonly=True)
        self.assertIn("updates: component write", lines)
        self.assertNotIn(INSTALL + "2", lines)
        self.assertEqual(lines.count("active motd [1]: Old"), 2)
        self.assertEqual(self.disk.read_bytes(), before)
        self.assertIn("active motd [2]: New", self.shell(b"update staged\nshutdown\n"))

    def test_foreign_disk_header_is_never_written(self):
        self.guest.stage(self.disk, 1, "pending")
        before = bytes(16) + self.disk.read_bytes()[16:]
        self.disk.write_bytes(before)
        lines = self.shell(b"status\nupdate staged\nshutdown\n")
        self.assertEqual(lines.count("updates: unrecognized component disk"), 3)
        self.assertIn("init: component storage unavailable", lines)
        self.assertEqual(self.disk.read_bytes(), before)

    def test_max_generation_and_full_length_log_like_payload(self):
        msg = ("PANIC FAULT valid release message " * 6)[:160]
        self.install(2**64 - 1, msg)
        self.guest.stage(self.disk, 1, "Older")
        before = self.disk.read_bytes()
        lines = self.shell(b"update staged\nshutdown\n")
        self.assertIn(OLD, lines)
        self.assertEqual(lines.count(f"active motd [{2**64 - 1}]: {msg}"), 2)
        self.assertEqual(self.disk.read_bytes(), before)

    def test_shell_handles_empty_unknown_overlong_and_edited_commands(self):
        lines = self.shell(b"\nunknown\n" + b"x"*80 + b"\nstatux\x7fs\rshutdown\n")
        self.assertEqual(lines.count("Unknown command"), 2)
        self.assertEqual(lines.count(DEFAULT), 2)
        self.assertEqual(self.disk.read_bytes(), self.blank)

    def test_user_mode_isolation(self):
        boot(self.guest.kernel, self.guest.probe, self.disk, b"",
             fault="FAULT ec=0x24 status=0xe addr=0x40080000")

    def test_unrecognized_header_extension_preserves_disk_on_all_update_paths(self):
        self.guest.stage(self.disk, 3, "Staged")
        good = self.disk.read_bytes()
        for offset in (16, 255, 511):
            with self.subTest(offset=offset):
                unknown = good[:offset] + b"?" + good[offset+1:]
                self.disk.write_bytes(unknown)
                lines = self.shell(b"update staged\nupdate\nstatus\nshutdown\n", network=False)
                self.assertEqual(lines.count("updates: unrecognized component disk"), 4)
                self.assertEqual(self.disk.read_bytes(), unknown)

    def test_conflicting_signed_slots_require_a_strictly_newer_release(self):
        first = self.guest.stage(self.disk, 12, "First signed release")
        second = self.guest.stage(self.disk, 12, "Different signed release")
        for a, b in ((first, second), (second, first)):
            with self.subTest(first=a[42:43]):
                before = sector(sector(self.blank, 2, a), 3, b)
                self.disk.write_bytes(before)
                lines = self.shell(b"status\nshutdown\n")
                self.assertIn("updates: conflicting approved components at generation 12", lines)
                self.assertEqual(lines.count(DEFAULT), 2)
                self.assertEqual(self.disk.read_bytes(), before)
                self.guest.stage(self.disk, 12, "Equally new")
                staged = self.disk.read_bytes()
                self.assertIn(OLD, self.shell(b"update staged\nshutdown\n"))
                self.assertEqual(self.disk.read_bytes(), staged)
                self.install(13, "Resolved")
                self.assertIn("active motd [13]: Resolved", self.shell())
        self.disk.write_bytes(sector(sector(self.blank, 2, first), 3, first))
        lines = self.shell()
        self.assertIn("active motd [12]: First signed release", lines)
        self.assertFalse(any("conflicting" in line for line in lines))

    def test_device_without_flush_preserves_the_last_approved_slot(self):
        self.install(1, "Stable")
        self.guest.stage(self.disk, 2, "Candidate")
        before = self.disk.read_bytes()
        lines = self.shell(b"update staged\nstatus\nshutdown\n", disk_cache="writethrough")
        self.assertEqual(self.disk.read_bytes(), before)
        self.assertIn("updates: storage flush unavailable", lines)
        self.assertEqual(lines.count("active motd [1]: Stable"), 2)
        self.assertIn("active motd [1]: Stable", self.shell())
        self.assertIn(INSTALL + "2", self.shell(b"update staged\nshutdown\n"))

    def test_io_error_never_acknowledges_an_unconfirmed_update(self):
        self.install(1, "Previous")
        self.guest.stage(self.disk, 2, "Next")
        previous = self.disk.read_bytes()
        for fault, message in [("write", "component write"), ("flush", "component flush"),
                               ("readback", "component readback")]:
            with self.subTest(fault=fault):
                self.disk.write_bytes(previous)
                lines = self.shell(b"update staged\nshutdown\n", disk_fault=fault)
                self.assertTrue(any(line.startswith("updates: " + message) for line in lines), lines)
                self.assertNotIn(INSTALL + "2", lines)
                after = self.disk.read_bytes()
                self.assertEqual(after[:1536], previous[:1536])
                self.assertEqual(after[2048:], previous[2048:])
                if fault == "write":
                    self.assertEqual(after, previous)
                # A write can reach disk even if its flush or readback fails. Both
                # permitted outcomes must boot a verified component and allow retry.
                recovered = self.shell(b"status\nupdate staged\nshutdown\n")
                boot_messages = [x for x in recovered if x.startswith("active motd [")]
                self.assertIn(boot_messages[0], ("active motd [1]: Previous", "active motd [2]: Next"))
                self.assertEqual(boot_messages[0], boot_messages[1])
                self.assertIn("active motd [2]: Next", recovered)
                self.assertIn("active motd [2]: Next", self.shell())

    def test_disk_and_init_paths_with_spaces_and_commas(self):
        disk = self.disk.with_name("Razr, Fold.img")
        self.disk.rename(disk)
        init = disk.with_suffix(".elf")
        shutil.copyfile(self.guest.init, init)
        self.assertIn(DEFAULT, boot(self.guest.kernel, init, disk))

    def test_promotion_signs_the_tested_contents_with_the_requested_key(self):
        work = self.disk.parent
        output = work / "qualified"
        key = self.guest.other / "dev.secret"
        trial = Guest(work / "trial", release_public=self.guest.other / "dev.pub")
        qualify(trial, work, 7, "Qualified", key, self.guest.qa / "dev.secret", output)
        raw, note = prepare(work / "expected", key, 7, "Qualified")
        expected = sign_test_result(work / "reference", self.guest.qa / "dev.secret",
                                    self.guest.other / "dev.pub", raw, note)
        self.assertEqual(output.read_bytes(), expected.read_bytes())

    def test_failed_guest_qualification_leaves_no_release_package(self):
        work = self.disk.parent
        output = work / "qualified"
        # The guest trusts a different release identity. The trial must fail before approval.
        with self.assertRaisesRegex(AssertionError, "Update did not activate"):
            qualify(self.guest, work, 7, "Candidate", self.guest.other / "dev.secret",
                    self.guest.qa / "dev.secret", output)
        self.assertFalse(output.exists())


def prepare(work, key, generation, message):
    work.mkdir(parents=True, exist_ok=True)
    raw, note = work / "component", work / "release-note"
    run(PUBLISHER, "pack", key, str(generation), message, raw)
    run(PUBLISHER, "release-note", key, raw, note)
    return raw, note


def sign_test_result(out, qa_key, release_pub, raw, note):
    run(PUBLISHER, "sign-qualification", qa_key, release_pub, raw, note, out)
    return out


def qualify(trial_guest, work, generation, message, signing_key, test_key, out):
    # The trial and final feed share the exact release-signed bytes, including their signature.
    # Only the disposable qualification signature is replaced after the network install and reboot.
    raw, note = prepare(work / "candidate", signing_key, generation, message)
    release_pub = signing_key.with_name("dev.pub")
    preview = sign_test_result(work / "trial.stone", trial_guest.qa / "dev.secret", release_pub, raw, note)
    disk = work / "candidate.img"
    run(PUBLISHER, "disk", disk)
    qualified = preview.read_bytes()
    network_trial(trial_guest, disk, qualified, generation, message)
    # Sign the precise release note and bytes that the trial guest consumed.
    manifest, tested_raw = split_bundle(qualified)
    final_raw, final_note = work / "tested-component", work / "tested-note"
    final_raw.write_bytes(tested_raw)
    final_note.write_bytes(manifest[:136])
    sign_test_result(out, test_key, release_pub, final_raw, final_note)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--promote", metavar="MESSAGE")
    parser.add_argument("--generation", type=int)
    parser.add_argument("--signing-key", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--test-key", type=Path)
    parser.add_argument("--feed", type=Path, help="publish the qualified component to this feed directory")
    args = parser.parse_args()
    options = [args.promote, args.generation, args.signing_key, args.test_key, args.out]
    if (args.feed or any(x is not None for x in options)) and not all(x is not None for x in options):
        parser.error("promotion requires --promote, --generation, --signing-key, --test-key and --out")
    run("make", "publisher", "test-format", "guest-deps", "boot-probe", "test-boot-trees", "test-native-drivers", "target/boot-host/stone-boot-image")
    with tempfile.TemporaryDirectory(prefix="stone-qa-") as name:
        work = Path(name)
        GuestTests.guest = Guest(work)
        NativeTests.image = GuestTests.guest.kernel.with_name("Image")
        OnlineTests.guest = GuestTests.guest
        UsabilityTests.guest = GuestTests.guest
        suite = unittest.TestSuite(unittest.defaultTestLoader.loadTestsFromTestCase(cls)
                                   for cls in (PublisherTests, GuestTests, OnlineTests, UsabilityTests, BootTests, NativeTests))
        if not unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful():
            raise SystemExit(1)
        if args.promote is not None:
            trial = Guest(work / "trial-build", release_public=args.signing_key.with_name("dev.pub").resolve())
            qualify(trial, work, args.generation, args.promote, args.signing_key, args.test_key, args.out)
            if args.feed:
                publish(args.feed, args.out.read_bytes())
            print("PASS qualified development package", flush=True)


if __name__ == "__main__":
    main()
