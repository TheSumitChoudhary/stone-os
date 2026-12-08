"""Exercise the Linux release CLI against disposable files."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor

ROOT = Path(__file__).resolve().parents[1]
PUBLISHER = ROOT / "target/release/stone-release"


class PublisherTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="stone publisher ")
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.keys = self.work / "keys"
        self.disk = self.work / "components.img"
        self.package = self.work / "update.stone"
        self.cli("keygen", self.keys)
        self.cli("disk", self.disk)
        self.cli("pack", self.keys / "dev.secret", "1", "First", self.package)

    def cli(self, *args, ok=True):
        result = subprocess.run([PUBLISHER, *args], capture_output=True, timeout=3)
        self.assertEqual(result.returncode == 0, ok, result.stderr.decode())
        return result

    def test_keys_are_private_unique_and_never_overwritten(self):
        second = self.work / "second"
        self.cli("keygen", second)
        for name in ["dev.secret", "dev.pub"]:
            with self.subTest(name=name):
                path = self.keys / name
                original = path.read_bytes()
                self.assertEqual(len(original), 32)
                self.assertNotEqual(original, (second / name).read_bytes())
                self.cli("keygen", self.keys, ok=False)
                self.assertEqual(original, path.read_bytes())
        self.assertEqual((self.keys / "dev.secret").stat().st_mode & 0o077, 0)

    def test_existing_public_key_cannot_acquire_an_unrelated_secret(self):
        (self.keys / "dev.secret").unlink()
        public = (self.keys / "dev.pub").read_bytes()
        self.cli("keygen", self.keys, ok=False)
        self.assertEqual(public, (self.keys / "dev.pub").read_bytes())
        self.assertFalse((self.keys / "dev.secret").exists())

    def test_interrupted_keygen_restores_the_original_public_key(self):
        pub = self.keys / "dev.pub"
        original = pub.read_bytes()
        secret = (self.keys / "dev.secret").read_bytes()
        pub.unlink()
        self.cli("keygen", self.keys)
        self.assertEqual(pub.read_bytes(), original)
        self.assertEqual((self.keys / "dev.secret").read_bytes(), secret)

    def test_concurrent_keygen_creates_one_consistent_identity(self):
        keys = self.work / "concurrent"
        def create(_):
            return subprocess.run([PUBLISHER, "keygen", keys], capture_output=True, timeout=5).returncode
        with ThreadPoolExecutor(max_workers=4) as pool:
            self.assertEqual(sorted(pool.map(create, range(4))), [0, 1, 1, 1])
        public = (keys / "dev.pub").read_bytes()
        (keys / "dev.pub").unlink()
        self.cli("keygen", keys)
        self.assertEqual(public, (keys / "dev.pub").read_bytes())

    def test_stage_writes_only_the_candidate_sector(self):
        before = self.disk.read_bytes()
        record = self.package.read_bytes()
        self.assertEqual(len(record), 512)
        self.assertEqual(len(before), 4096)
        self.assertEqual(before[:16], b"STONEOS-MOTD-V1\0")
        self.cli("stage", self.package, self.disk)
        self.assertEqual(self.disk.read_bytes(), before[:512] + record + before[1024:])

    def test_init_and_pack_preserve_existing_outputs(self):
        for path, args in [
            (self.disk, ("disk", self.disk)),
            (self.package, ("pack", self.keys / "dev.secret", "2", "Second", self.package)),
        ]:
            before = path.read_bytes()
            self.cli(*args, ok=False)
            self.assertEqual(before, path.read_bytes())

    def test_stage_rejects_wrong_sized_packages_without_writing(self):
        before = self.disk.read_bytes()
        for size in [0, 1, 511, 513, 4096]:
            with self.subTest(size=size):
                self.package.write_bytes(bytes(size))
                self.cli("stage", self.package, self.disk, ok=False)
                self.assertEqual(before, self.disk.read_bytes())

    def test_stage_rejects_wrong_disk_geometry_and_format_without_writing(self):
        good = self.disk.read_bytes()
        for contents in [b"", good[:15], good[:-1], good + b"!", bytes(4096), good[:16] + b"?" + good[17:]]:
            with self.subTest(size=len(contents)):
                self.disk.write_bytes(contents)
                self.cli("stage", self.package, self.disk, ok=False)
                self.assertEqual(contents, self.disk.read_bytes())

    def test_non_regular_target_returns_without_waiting_for_input(self):
        fifo = self.work / "pipe"
        os.mkfifo(fifo)
        self.cli("stage", self.package, fifo, ok=False)

    def test_non_regular_package_and_key_are_rejected_promptly(self):
        fifo = self.work / "input"
        os.mkfifo(fifo)
        before = self.disk.read_bytes()
        self.cli("stage", fifo, self.disk, ok=False)
        self.assertEqual(before, self.disk.read_bytes())
        out = self.work / "rejected"
        self.cli("pack", fifo, "1", "A", out, ok=False)
        self.assertFalse(out.exists())

    def test_invalid_generation_and_message_leave_no_output(self):
        for version, text in [
            ("0", "A"), ("-1", "A"), (str(2**64), "A"), ("one", "A"),
            ("1", ""), ("1", "ü"), ("1", "a\nb"), ("1", "a" * 161),
        ]:
            with self.subTest(version=version, text=text):
                out = self.work / "rejected"
                self.cli("pack", self.keys / "dev.secret", version, text, out, ok=False)
                self.assertFalse(out.exists())

    def test_invalid_key_length_leaves_no_package(self):
        key = self.keys / "bad"
        for size in [0, 31, 33, 64]:
            key.write_bytes(bytes(size))
            out = self.work / "rejected"
            self.cli("pack", key, "1", "A", out, ok=False)
            self.assertFalse(out.exists())

    def test_same_input_produces_identical_signed_package(self):
        other = self.work / "second.stone"
        self.cli("pack", self.keys / "dev.secret", "1", "First", other)
        self.assertEqual(self.package.read_bytes(), other.read_bytes())
