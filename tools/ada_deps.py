"""Build the pinned portable cryptography and TCP/IP libraries used by the freestanding guest."""

from concurrent.futures import ThreadPoolExecutor
import fcntl
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path(os.environ.get("STONE_DEP_CACHE", ROOT / "target/dependencies")).resolve()
CC = os.environ.get("AARCH64_CC", "aarch64-linux-gnu-gcc")
FLAGS = "-Os -ffreestanding -fno-builtin -fno-pie -fno-stack-protector -ffunction-sections -fdata-sections -mno-outline-atomics -mstrict-align".split()
PACKAGES = [
    (
        "l/lwip/lwip_2.2.1+dfsg1.orig.tar.xz",
        "lwip-2.2.1",
        "83729c274c499d3348e9fbbe043a3113f3fa8953e7efddc7c21c7fcbb1f2b7b1",
    ),
    (
        "libs/libsodium/libsodium_1.0.22.orig.tar.gz",
        "libsodium-1.0.22-RELEASE",
        "5838bb0c3da6148c24ebe531d1ed1297de9a87aea77d426bcd99f289e681631c",
    ),
]


def unpack_source(spec):
    url, name, digest = spec
    CACHE.mkdir(parents=True, exist_ok=True)
    archive = CACHE / Path(url).name
    if not archive.exists():
        with tempfile.NamedTemporaryFile(dir=CACHE, delete=False) as f:
            with urlopen("https://deb.debian.org/debian/pool/main/" + url, timeout=60) as response:
                f.write(response.read())
        if hashlib.sha256(Path(f.name).read_bytes()).hexdigest() != digest:
            Path(f.name).unlink()
            raise ValueError("invalid dependency checksum: " + name)
        os.replace(f.name, archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
        raise ValueError("invalid dependency checksum: " + name)
    dest = CACHE / name
    if not dest.exists():
        with tempfile.TemporaryDirectory(dir=CACHE) as temp:
            with tarfile.open(archive) as t:
                t.extractall(temp, filter="data")
            os.rename(Path(temp) / name, dest)
    return dest


def source(spec):
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / ".extract.lock").open("ab") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        return unpack_source(spec)


def build(dest):
    dest.mkdir(parents=True, exist_ok=True)
    lwip, sodium = (source(spec) for spec in PACKAGES)
    sod = sodium / "src/libsodium"
    core = lwip / "src/core"
    config = ROOT / "ada/config"
    inc = ["-I" + str(config), "-I" + str(lwip / "src/include")]
    crypto = [
        "crypto_core/ed25519/ref10/ed25519_ref10.c",
        "crypto_sign/ed25519/ref10/open.c",
        "crypto_sign/ed25519/ref10/sign.c",
        "crypto_hash/sha512/cp/hash_sha512_cp.c",
        "crypto_hash/sha256/cp/hash_sha256_cp.c",
        "crypto_verify/verify.c",
        "sodium/utils.c",
    ]
    sodium_flags = [
        "-I" + str(sod / "include/sodium"),
        "-I" + str(sod / "include"),
        "-DCONFIGURED=1",
        "-DHAVE_TI_MODE=1",
        "-DNATIVE_LITTLE_ENDIAN=1",
    ]
    files = (
        [(x, inc) for x in sorted(core.glob("*.c"))]
        + [(x, inc) for x in sorted((core / "ipv4").glob("*.c"))]
        + [(lwip / "src/netif/ethernet.c", inc)]
    )
    files += [(sod / x, sodium_flags) for x in crypto]

    def compile_one(pair):
        src, flags = pair
        out = dest / (src.stem + ".o")
        subprocess.run([CC, *FLAGS, *flags, "-c", src, "-o", out], check=True)
        return out

    with ThreadPoolExecutor(max_workers=4) as pool:
        objs = list(pool.map(compile_one, files))
    subprocess.run(["aarch64-linux-gnu-ar", "rcs", dest / "libnetwork_crypto.a", *objs], check=True)
    # Ask the target C compiler for ABI constants. No C adapter runs in the guest.
    fields = ["input", "output", "linkoutput", "mtu", "hwaddr", "hwaddr_len", "flags", "name"]
    values = {f: "offsetof(struct netif," + f + ")" for f in fields}
    values.update(
        if_size="sizeof(struct netif)",
        pbuf_total="offsetof(struct pbuf,tot_len)",
        raw_layer="PBUF_RAW",
        pool_type="PBUF_POOL",
    )
    probe = '#include <stddef.h>\n#include "lwip/netif.h"\n#include "lwip/pbuf.h"\nvoid probe(void){\n'
    for n, expr in values.items():
        probe += f'asm volatile (".equ stone_{n}, %c0" :: "i"({expr}));\n'
    asm = subprocess.check_output(
        [CC, *inc, "-S", "-x", "c", "-o", "-", "-"], input=(probe + "}").encode()
    ).decode()
    pairs = re.findall(r"\.equ stone_(\w+), (\d+)", asm)
    assert len(pairs) == len(values)
    (dest / "lwip_layout.ads").write_text(
        "package Lwip_Layout is\n"
        + "".join(f"   N_{n} : constant := {v};\n" for n, v in pairs)
        + "end Lwip_Layout;\n"
    )


if __name__ == "__main__":
    import sys

    dest = Path(sys.argv[1]).resolve()
    dest.mkdir(parents=True, exist_ok=True)
    with (dest / ".compile.lock").open("ab") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        with tempfile.TemporaryDirectory(dir=dest) as temp:
            build(Path(temp))
            for name in ["libnetwork_crypto.a", "lwip_layout.ads"]:
                os.replace(Path(temp) / name, dest / name)
