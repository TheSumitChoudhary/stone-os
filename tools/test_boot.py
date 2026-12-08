"""Exercise the boot protocol through QEMU firmware and the public inspection tools."""

import json
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
import time
import unittest

from guest_console import ROOT

BOOT = ROOT / "target/boot-probe/Image"
HOST = ROOT / "target/boot-host"
U32 = struct.Struct(">I").pack
BEGIN = U32(1)
END_NODE = U32(2)
END = U32(9)
ROOT_NODE = BEGIN + bytes(4)


def prop(value, key=0):
    return U32(3) + U32(len(value)) + U32(key) + value + bytes(-len(value) % 4)


def tree(nodes, names=b"compatible\0"):
    return (
        struct.pack(
            ">10I",
            0xD00DFEED,
            56 + len(nodes) + len(names),
            56,
            56 + len(nodes),
            40,
            17,
            16,
            0,
            len(names),
            len(nodes),
        )
        + bytes(16)
        + nodes
        + names
    )


def device_tree(value):
    return tree(ROOT_NODE + prop(value) + END_NODE + END)


def firmware_record(directory, machine, expected, dtb=None):
    address = 0x80040 if machine == "raspi3b" else 0x40080040
    monitor = directory / "monitor.sock"
    memory = directory / "record.bin"
    args = [
        "qemu-system-aarch64",
        "-machine",
        machine,
        "-nodefaults",
        "-nic",
        "none",
        "-display",
        "none",
        "-serial",
        "none",
        "-monitor",
        "none",
        "-qmp",
        f"unix:{monitor},server=on,wait=off",
        "-kernel",
        BOOT,
    ]
    if machine != "raspi3b":
        args += ["-cpu", "cortex-a57", "-m", "128M"]
    if dtb is not None:
        args += ["-dtb", dtb]
    deadline = time.monotonic() + 12
    with subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE) as proc:
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
                while True:
                    try:
                        sock.connect(str(monitor))
                        break
                    except (FileNotFoundError, ConnectionRefusedError):
                        if proc.poll() is not None:
                            raise AssertionError(proc.stderr.read().decode())
                        if time.monotonic() >= deadline:
                            raise AssertionError("QEMU monitor did not start")
                        time.sleep(0.025)
                sock.settimeout(4)
                with sock.makefile("rwb", buffering=0) as stream:

                    def command(name, **args):
                        stream.write(
                            (json.dumps({"execute": name, "arguments": args}) + "\n").encode()
                        )
                        while True:
                            result = json.loads(stream.readline())
                            if "return" in result:
                                return
                            if "error" in result:
                                raise AssertionError(result["error"])

                    assert "QMP" in json.loads(stream.readline())
                    command("qmp_capabilities")
                    while time.monotonic() < deadline:
                        command("pmemsave", val=address, size=16, filename=str(memory))
                        data = memory.read_bytes()
                        if data[:8] == b"STONEABI" and data[8:12] != bytes([255]) * 4:
                            result = struct.unpack_from("<II", data, 8)
                            if result != expected:
                                raise AssertionError((machine, result, expected))
                            return
                        time.sleep(0.025)
                    raise AssertionError("Boot probe did not complete")
        finally:
            proc.kill()
            proc.wait()


class BootTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="stone-boot-")
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)

    def inspect(self, blob, expected):
        file = self.directory / "board.dtb"
        file.write_bytes(blob)
        run = subprocess.run([HOST / "stone-dtb", file], capture_output=True, text=True, timeout=3)
        self.assertEqual(run.stdout.strip(), expected, run.stderr)
        self.assertEqual(run.returncode, int(expected == "INVALID_TREE"))

    def test_compatibility_is_exact_root_scoped_and_family_only(self):
        for raw, expected in [
            (b"qcom,alor\0", "QUALCOMM_ALOR"),
            (b"vendor,phone\0qcom,alor\0", "QUALCOMM_ALOR"),
            (b"linux,dummy-virt\0", "QEMU_VIRT"),
            (b"qcom,alor-old\0", "OTHER_BOARD"),
            (b"qcom,alor", "INVALID_TREE"),
            (b"\0", "INVALID_TREE"),
            (b"linux,dummy-virt\0qcom,alor\0", "INVALID_TREE"),
        ]:
            with self.subTest(raw=raw):
                self.inspect(device_tree(raw), expected)
        child = BEGIN + b"cpu\0" + prop(b"qcom,alor\0") + END_NODE
        self.inspect(tree(ROOT_NODE + child + END_NODE + END), "OTHER_BOARD")
        self.inspect(
            tree(ROOT_NODE + child + prop(b"qcom,alor\0") + END_NODE + END), "INVALID_TREE"
        )
        self.inspect(tree(ROOT_NODE + prop(b"qcom,alor\0") * 2 + END_NODE + END), "INVALID_TREE")

    def test_truncation_at_every_byte_and_oversized_tree(self):
        good = device_tree(b"linux,dummy-virt\0")
        for cut in range(len(good)):
            with self.subTest(cut=cut):
                self.inspect(good[:cut], "INVALID_TREE")
        self.inspect(bytes(2 * 1024 * 1024 + 1), "INVALID_TREE")

    def test_header_sections_tokens_and_strings(self):
        good = device_tree(b"qcom,alor\0")
        for offset, value in [
            (0, 0),
            (4, 39),
            (4, 2**32 - 1),
            (8, 55),
            (8, 60),
            (12, 40),
            (16, 33),
            (20, 16),
            (24, 18),
            (32, 2**32 - 1),
            (36, 2**32 - 1),
            (40, 1),
            (56, 2),
            (64, 17),
            (68, 2**32 - 1),
            (72, 2**32 - 1),
        ]:
            with self.subTest(offset=offset, value=value):
                self.inspect(good[:offset] + U32(value) + good[offset + 4 :], "INVALID_TREE")
        self.inspect(good[:-1] + b"x", "INVALID_TREE")
        for tokens in [
            END,
            ROOT_NODE + END,
            ROOT_NODE + END_NODE * 2 + END,
            ROOT_NODE + END_NODE + ROOT_NODE + END_NODE + END,
            ROOT_NODE + END_NODE + END + U32(4),
        ]:
            self.inspect(tree(tokens), "INVALID_TREE")
        self.inspect(
            tree(U32(4) + ROOT_NODE + U32(4) + prop(b"qcom,alor\0") + END_NODE + U32(4) + END),
            "QUALCOMM_ALOR",
        )

    def test_real_firmware_entry_from_el1_and_el2(self):
        for enabled, el in [("off", 1), ("on", 2)]:
            with self.subTest(el=el):
                firmware_record(self.directory, "virt,virtualization=" + enabled, (2, el))

    def test_firmware_entry_at_different_ram_base_without_tree(self):
        firmware_record(self.directory, "raspi3b", (0, 2))

    def test_boot_v4_matches_the_reference_and_rejects_corruption(self):
        image = BOOT.with_name("probe-boot-v4.img")
        raw = BOOT.read_bytes()
        packed = image.read_bytes()
        self.assertEqual(packed[:8], b"ANDROID!")
        self.assertEqual(
            struct.unpack_from("<9I", packed, 8), (len(raw), 0, 0, 1584, 0, 0, 0, 0, 4)
        )
        self.assertEqual(packed[44:4096], bytes(4096 - 44))
        self.assertEqual(packed[4096 : 4096 + len(raw)], raw)
        self.assertEqual(len(packed), 4096 + ((len(raw) + 4095) // 4096) * 4096)
        self.assertFalse(any(packed[4096 + len(raw) :]))
        tool = HOST / "stone-probe-image"
        copy = self.directory / "candidate.img"
        subprocess.run([tool, "pack", BOOT, copy], check=True)
        self.assertEqual(copy.read_bytes(), packed)
        subprocess.run([tool, "check", BOOT, copy], check=True)
        self.assertNotEqual(
            subprocess.run([tool, "pack", BOOT, copy], capture_output=True).returncode, 0
        )
        self.assertEqual(copy.read_bytes(), packed)
        for index in [
            0,
            8,
            12,
            16,
            20,
            24,
            40,
            44,
            1580,
            4095,
            4096,
            4096 + len(raw) - 1,
            len(packed) - 1,
        ]:
            with self.subTest(byte=index):
                changed = bytearray(packed)
                changed[index] ^= 1
                copy.write_bytes(changed)
                self.assertNotEqual(
                    subprocess.run([tool, "check", BOOT, copy], capture_output=True).returncode, 0
                )
        for data in [b"", packed[:4096], packed[:-1], packed + b"x", raw]:
            copy.write_bytes(data)
            self.assertNotEqual(
                subprocess.run([tool, "check", BOOT, copy], capture_output=True).returncode, 0
            )
        wrong = self.directory / "other-kernel"
        for index in [8, 16, 24, 56, 64, 72]:
            changed = bytearray(raw)
            if index == 16:
                changed[16:24] = bytes(8)
            else:
                changed[index] ^= 1
            wrong.write_bytes(changed)
            output = self.directory / "unexpected.img"
            self.assertNotEqual(
                subprocess.run([tool, "pack", wrong, output], capture_output=True).returncode, 0
            )
            self.assertFalse(output.exists())

    def test_read_only_android_device_identification(self):
        fields = ["blanc", "XT2651-2", "canoe", "_b", "1", "locked", "green"]

        def run(values):
            return subprocess.run(
                [HOST / "stone-phone-check"],
                input="".join(v + "\n" for v in values),
                capture_output=True,
                text=True,
                timeout=2,
            )

        for state, message in [
            (fields, "locked bootloader"),
            (fields[:4] + ["0", "unlocked", "orange"], "unlocked bootloader"),
        ]:
            result = run(state)
            self.assertEqual(result.returncode, 0)
            self.assertIn(message, result.stdout)
            self.assertIn("Native Stone OS phone release unavailable", result.stdout)
        for offset, wrong in [
            (0, "other"),
            (1, "XT2651-1"),
            (2, "unknown"),
            (3, ""),
            (4, "0"),
            (5, ""),
            (6, "red"),
        ]:
            with self.subTest(offset=offset):
                data = fields.copy()
                data[offset] = wrong
                self.assertNotEqual(run(data).returncode, 0)
        for n in range(len(fields)):
            self.assertNotEqual(run(fields[:n]).returncode, 0)
        self.assertNotEqual(run(fields + ["extra"]).returncode, 0)
