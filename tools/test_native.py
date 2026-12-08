"""Run the shipping Image with a relocated load address and a modeled Qualcomm serial port."""

import socket
import struct
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

from test_boot import BEGIN, END, END_NODE, HOST, ROOT_NODE, U32, prop, tree


def alor_tree(change=None, psci=False):
    names = bytearray()
    wrapper = "qcom,qupv3_1_geni_se@ac0000"
    uart = "qcom,qup_uart@a9c000"
    path = f"/soc/{wrapper}/{uart}:115200n8"

    def props(node, **items):
        out = bytearray()
        for key, value in items.items():
            key = {"address": "#address-cells", "size": "#size-cells", "stdout": "stdout-path"}.get(
                key, key
            )
            if change and change[:2] == (node, key):
                value = change[2]
            if value is None:
                continue
            if isinstance(value, str):
                value = value.encode() + b"\0"
            elif isinstance(value, int):
                value = U32(value)
            out.extend(prop(value, len(names)))
            names.extend(key.encode() + b"\0")
        return out

    def node(name, data):
        name = name.encode() + b"\0"
        return BEGIN + name + bytes(-len(name) % 4) + data + END_NODE

    root = props("/", compatible="qcom,alor", address=2, size=2)
    chosen = node("chosen", props("chosen", stdout=path))
    soc = props("soc", compatible="simple-bus", address=2, size=2, ranges=bytes(16) + U32(16) + U32(0))
    qup = props("qup", compatible="qcom,geni-se-qup", address=1, size=1, ranges=b"", status="ok")
    serial = props(
        "uart", compatible="qcom,geni-debug-uart", reg=U32(0xA9C000) + U32(0x4000), status="okay"
    )
    power = node("psci", props("psci", compatible="arm,psci-1.0", method="smc")) if psci else b""
    return tree(
        ROOT_NODE
        + root
        + chosen
        + node("soc", soc + node(wrapper, qup + node(uart, serial)) + power)
        + END_NODE
        + END,
        bytes(names),
    )


class SerialEngine:
    """Only model the register boundary. The driver, MMU, exceptions and shell run in QEMU."""

    def __init__(self, command=b"help\rshutdown\r", fault=None):
        self.rx = bytearray(command)
        self.tx = bytearray()
        self.registers = {0x68: 0x201, 0x48: 0x11, 0x4C: 0x11}
        self.writes = []
        self.fault = fault
        if fault == "busy":
            self.registers[0x40] = 1
        if fault == "dma":
            self.registers[0x258] = 1

    def read(self, reg):
        if reg == 0x804 and self.rx:
            words = (len(self.rx) + 3) // 4
            return words | (0x80000000 + (len(self.rx) % 4 << 28) if words == 1 else 0)
        if reg == 0x780:
            assert self.rx
            data = self.rx[:4]
            del self.rx[:4]
            return int.from_bytes(data, "little")
        return self.registers.get(reg, 0)

    def write(self, reg, value):
        self.writes.append(reg)
        self.registers[reg] = value
        if reg == 0x618:
            self.registers[0x610] = self.read(0x610) & ~value
        elif reg == 0x630:
            assert value == 1 << 27
            self.registers[0x40] = self.read(0x40) | 0x1000
        elif reg == 0x600:
            assert value == 1 << 27 and not (self.read(0x40) & 1) and self.read(0x270) == 1
            self.registers[0x40] |= 1
        elif reg == 0x700:
            assert self.read(0x40) & 1 and 0 <= value <= 255
            self.registers[0x40] &= ~1
            self.registers[0x610] = 8 if self.fault == "tx-error" else 1
            if self.fault != "tx-error":
                self.tx.append(value)


def relocated_args(directory, image, base=0x41880000):
    # A firmware handoff shim preserves x0..x3 while branching to the second load address.
    shim = directory / "handoff.bin"
    shim.write_bytes(struct.pack("<IIQ", 0x58000044, 0xD61F0080, base))
    return [
        "qemu-system-aarch64",
        "-nodefaults",
        "-display",
        "none",
        "-monitor",
        "none",
        "-nic",
        "none",
        "-machine",
        "virt,virtualization=on",
        "-cpu",
        "cortex-a57",
        "-m",
        "128M",
        "-kernel",
        shim,
        "-device",
        f"loader,file={image},addr={base},force-raw=on",
    ]


def exercise_alor(directory, image, dtb, model):
    symbols = subprocess.check_output(["aarch64-linux-gnu-nm", image.with_name("stone-kernel")], text=True)
    addresses = {
        parts[2]: int(parts[0], 16)
        for line in symbols.splitlines()
        if len(parts := line.split()) == 3
        and parts[2] in ("stone_read32", "stone_write32", "stone_native_park")
    }
    read, write, park = (addresses[key] for key in ("stone_read32", "stone_write32", "stone_native_park"))
    endpoint = directory / "cpu.sock"
    args = [
        *relocated_args(directory, image),
        "-dtb",
        dtb,
        "-serial",
        "none",
        "-S",
        "-gdb",
        f"unix:{endpoint},server=on,wait=off",
    ]
    with subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE) as proc:
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
                deadline = time.monotonic() + 25
                while True:
                    try:
                        sock.connect(str(endpoint))
                        break
                    except (FileNotFoundError, ConnectionRefusedError):
                        if proc.poll() is not None:
                            raise AssertionError(proc.stderr.read().decode())
                        if time.monotonic() > deadline:
                            raise AssertionError("debug port unavailable")
                        time.sleep(0.01)
                sock.settimeout(8)
                with sock.makefile("rwb") as stream:

                    def packet(request):
                        payload = request.encode()
                        stream.write(b"$" + payload + b"#" + f"{sum(payload) % 256:02x}".encode())
                        stream.flush()
                        assert stream.read(2) == b"+$"
                        data = bytearray()
                        while (ch := stream.read(1)) != b"#":
                            if not ch or len(data) > 32768:
                                raise AssertionError("invalid debugger reply")
                            data.extend(ch)
                        assert int(stream.read(2), 16) == sum(data) % 256
                        stream.write(b"+")
                        stream.flush()
                        return data.decode()

                    early_park = park + 0x01800000
                    for address in (read, write, park, early_park):
                        assert packet(f"Z1,{address:x},4") == "OK"
                    while time.monotonic() < deadline:
                        stop = packet("c")
                        if stop.startswith("W00"):
                            assert proc.wait(timeout=4) == 0
                            return "powered off"
                        assert stop[0] in "TS", stop
                        regs = bytearray.fromhex(packet("g"))
                        pc = struct.unpack_from("<Q", regs, 32 * 8)[0]
                        if pc in (park, early_park):
                            return "halted" if pc == park else "unsupported board"
                        assert pc in (read, write), hex(pc)
                        address, value = struct.unpack_from("<QQ", regs)
                        assert 0xA9C000 <= address < 0xAA0000, hex(address)
                        if pc == read:
                            struct.pack_into("<Q", regs, 0, model.read(address - 0xA9C000))
                        else:
                            model.write(address - 0xA9C000, value)
                        regs[32 * 8 : 33 * 8] = regs[30 * 8 : 31 * 8]  # complete this MMIO access
                        assert packet("G" + regs.hex()) == "OK"
                    raise AssertionError("board did not halt within test deadline")
        finally:
            proc.kill()
            proc.wait()


class NativeTests(unittest.TestCase):
    image: Path

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="stone-native-")
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.tree = self.directory / "firmware.dtb"

    def test_console_selection_rejects_wrong_mapping_or_disabled_ancestors(self):
        for change in [
            None,
            ("chosen", "stdout-path", "serial1"),
            ("soc", "ranges", b""),
            ("qup", "ranges", None),
            ("qup", "status", "disabled"),
            ("uart", "status", "reserved"),
            ("qup", "#address-cells", 2),
            ("uart", "compatible", "qcom,other"),
            ("uart", "reg", U32(0xA9C000) + U32(0x1000)),
            ("/", "compatible", "qcom,other"),
        ]:
            with self.subTest(change=change):
                self.tree.write_bytes(alor_tree(change))
                result = subprocess.run(
                    [HOST / "stone-dtb", "--board", self.tree], capture_output=True, text=True, check=False
                )
                self.assertEqual(result.stdout.strip(), "UNSUPPORTED" if change else "ALOR_UART")
                self.assertEqual(result.returncode, int(bool(change)))

    def test_relocated_alor_boot_enters_real_user_shell(self):
        self.tree.write_bytes(alor_tree())
        model = SerialEngine()
        self.assertEqual(exercise_alor(self.directory, self.image, self.tree, model), "halted")
        transcript = model.tx.decode().splitlines()
        self.assertIn("Stone OS | Qualcomm Alor | Ada kernel EL1", transcript)
        self.assertIn("kernel: first syscall from EL0", transcript)
        self.assertIn("stone> help", transcript)
        self.assertIn("stone> shutdown", transcript)
        self.assertEqual(transcript[-1], "kernel: halted")

    def test_firmware_poweroff_from_the_user_shell(self):
        self.tree.write_bytes(alor_tree(psci=True))
        model = SerialEngine(b"shutdown\n")
        self.assertEqual(exercise_alor(self.directory, self.image, self.tree, model), "powered off")
        self.assertTrue(model.tx.endswith(b"kernel: shutdown\r\n"))

    def test_relocated_port_stops_on_busy_dma_and_transmit_error(self):
        for fault in ("busy", "dma", "tx-error"):
            with self.subTest(fault=fault):
                self.tree.write_bytes(alor_tree())
                model = SerialEngine(fault=fault)
                self.assertEqual(exercise_alor(self.directory, self.image, self.tree, model), "halted")
                self.assertFalse(model.tx)
                if fault != "tx-error":
                    self.assertFalse(model.writes)
        self.tree.write_bytes(alor_tree(("qup", "status", "disabled")))
        model = SerialEngine()
        self.assertEqual(exercise_alor(self.directory, self.image, self.tree, model), "unsupported board")
        self.assertFalse(model.writes)

    def test_relocated_user_mode_cannot_read_kernel_memory(self):
        # Use the existing isolation-test init in the same raw boot layout.
        init = self.directory / "isolation.bin"
        subprocess.run(
            ["aarch64-linux-gnu-objcopy", "-O", "binary", self.image.with_name("isolation-init"), init],
            check=True,
        )
        image = self.directory / "Image"
        data = bytearray(self.image.read_bytes())
        offset = 0x40400000 - 0x40080000
        code = init.read_bytes()
        data[offset : offset + len(code)] = code
        image.write_bytes(data)
        run = subprocess.run(
            [*relocated_args(self.directory, image), "-serial", "stdio"],
            capture_output=True,
            timeout=8,
            check=True,
            text=True,
        )
        self.assertIn("kernel: first syscall from EL0", run.stdout)
        self.assertIn("FAULT ec=0x24 status=0xe addr=0x40080000", run.stdout)

    def test_v4_contains_the_kernel_and_user_image(self):
        candidate = self.directory / "stone-boot-v4.img"
        tool = HOST / "stone-boot-image"
        subprocess.run([tool, "pack", self.image, candidate], check=True)
        subprocess.run([tool, "check", self.image, candidate], check=True)
        data = candidate.read_bytes()
        self.assertEqual(data[:8], b"ANDROID!")
        self.assertEqual(data[4096:], self.image.read_bytes())
        with candidate.open("r+b") as f:
            f.seek(4096 + 0x380000)
            opcode = f.read(1)[0]
            f.seek(-1, 1)
            f.write(bytes([opcode ^ 1]))
        self.assertNotEqual(
            subprocess.run(
                [tool, "check", self.image, candidate], capture_output=True, check=False
            ).returncode,
            0,
        )
