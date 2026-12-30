#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

"""Unit tests for scripts/package-nas-fpk.py (stdlib unittest only).

Seam: the public CLI / repack() / self_check() interface. Tests assert observable
FPK structure (outer and inner tar members, TarInfo metadata, gzip layering,
manifest checksum/version, ELF architecture and template bytes), never private
counters or formatting details.
"""

from __future__ import annotations

import copy
import gzip
import hashlib
import importlib.util
import io
import struct
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path

_MODULE_PATH = Path(__file__).resolve().parent / "package-nas-fpk.py"
_SPEC = importlib.util.spec_from_file_location("package_nas_fpk", _MODULE_PATH)
assert _SPEC is not None and _SPEC.loader is not None
pack = importlib.util.module_from_spec(_SPEC)
sys.modules["package_nas_fpk"] = pack
_SPEC.loader.exec_module(pack)

REPO_ROOT = Path(__file__).resolve().parents[1]
DELIVERY_ROOT = REPO_ROOT.parent
BASELINE_FPK = DELIVERY_ROOT / "OpenRemote-NAS-Server.fpk"
TEMPLATE_DIR = REPO_ROOT / "deploy" / "nas-fpk"

# Inner tar member names and metadata of the delivery 2.1.6 baseline, in order.
INNER_SPEC = [
    (".DS_Store", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("docker", tarfile.DIRTYPE, 0o777, 0, 0, 1798511063),
    ("docker/Dockerfile", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("docker/bin", tarfile.DIRTYPE, 0o777, 0, 0, 1798511063),
    ("docker/bin/launcher-amd64", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("docker/bin/launcher-arm64", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("docker/bin/open-remote-linux-amd64", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("docker/bin/open-remote-linux-arm64", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("docker/docker-compose.yaml", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("ui", tarfile.DIRTYPE, 0o777, 0, 0, 1798511063),
    ("ui/.DS_Store", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("ui/config", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("ui/images", tarfile.DIRTYPE, 0o777, 0, 0, 1798511063),
    ("ui/images/.DS_Store", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("ui/images/icon_256.png", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("ui/images/icon_64.png", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("config", tarfile.DIRTYPE, 0o777, 0, 0, 1798511063),
    ("config/.DS_Store", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("config/privilege", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("config/resource", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
]

OUTER_SPEC = [
    ("app.tgz", tarfile.REGTYPE, 0o666, 0, 0, 1798511065),
    ("cmd", tarfile.DIRTYPE, 0o777, 0, 0, 1798511063),
    ("cmd/.DS_Store", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("cmd/config_callback", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("cmd/config_init", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("cmd/install_callback", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("cmd/install_init", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("cmd/main", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("cmd/uninstall_callback", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("cmd/uninstall_init", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("cmd/upgrade_callback", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("cmd/upgrade_init", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("config", tarfile.DIRTYPE, 0o777, 0, 0, 1798511063),
    ("config/.DS_Store", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("config/privilege", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("config/resource", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("ICON.PNG", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("ICON_256.PNG", tarfile.REGTYPE, 0o666, 0, 0, 1798511063),
    ("manifest", tarfile.REGTYPE, 0o666, 0, 0, 1798511065),
    ("wizard", tarfile.DIRTYPE, 0o777, 0, 0, 1798511063),
]

VERSION = "2.1.7"
CHANGELOG = "2.1.7 纯 TCP 中转优化；"


def make_elf(e_machine: int, size: int = 4096, tag: bytes = b"NEW") -> bytes:
    """Return a deterministic fake ELF64 little-endian blob with e_machine set."""
    header = bytearray(b"\x7fELF" + b"\x02\x01\x01" + b"\x00" * 9 + b"\x00" * 48)
    struct.pack_into("<HHIQQQIHHHHHH", header, 16, 2, e_machine, 1, 0, 0, 0, 0, 64, 0, 0, 0, 0, 0)
    body = bytes(header) + tag * ((size - len(header)) // len(tag) + 1)
    return body[:size]


def make_df_compose() -> tuple[bytes, bytes]:
    dockerfile = (
        "ARG TARGETARCH\n"
        "FROM scratch\n"
        "ARG TARGETARCH\n"
        "COPY --chmod=0755 bin/open-remote-linux-${TARGETARCH} /open-remote\n"
        "ENV HTTP_PORT=18080 HTTP_BIND=127.0.0.1 TURN_PORT=3478 DATA_DIR=/data "
        "PATH_PREFIX=or,app/openremote GATEWAY_SOCKET=/app/target/app.sock "
        "TURN_MIN_PORT=49160 TURN_MAX_PORT=49259\n"
        'ENTRYPOINT ["/open-remote", "nas"]\n'
    ).encode("utf-8")
    compose = (
        "services:\r\n"
        "  openremote:\r\n"
        "    build:\r\n"
        "      context: ${TRIM_APPDEST}/docker\r\n"
        "      dockerfile: Dockerfile\r\n"
        "    image: openremote-gateway-server:2.1.7\r\n"
        "    container_name: openremote-gateway\r\n"
        "    restart: unless-stopped\r\n"
        "    pull_policy: never\r\n"
        "    volumes:\r\n"
        "      - ${TRIM_APPDEST}:/app/target:rw\r\n"
        "      - ${TRIM_PKGVAR}/data:/data\r\n"
        "      - /:/host:rslave\r\n"
        "    environment:\r\n"
        "      TZ: Asia/Shanghai\r\n"
        '      HTTP_PORT: "18080"\r\n'
        '      HTTP_BIND: "127.0.0.1"\r\n'
        '      PATH_PREFIX: "or,app/openremote"\r\n'
        "      GATEWAY_SOCKET: /app/target/app.sock\r\n"
        '      TURN_MIN_PORT: "49160"\r\n'
        '      TURN_MAX_PORT: "49259"\r\n'
        '      PUBLIC_IP: "114.66.37.59"\r\n'
    ).encode("utf-8")
    return dockerfile, compose


def make_tar(spec: list[tuple], payloads: dict[str, bytes]) -> bytes:
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.PAX_FORMAT) as tf:
        for name, ttype, mode, uid, gid, mtime in spec:
            info = tarfile.TarInfo(name)
            info.type = ttype
            info.mode = mode
            info.uid = uid
            info.gid = gid
            info.mtime = mtime
            data = payloads.get(name, b"") if ttype == tarfile.REGTYPE else b""
            info.size = len(data)
            tf.addfile(info, io.BytesIO(data) if ttype == tarfile.REGTYPE else None)
    return buf.getvalue()


def make_manifest(app_tgz: bytes, version: str = "2.1.6") -> bytes:
    return (
        f"appname               = openremote\r\n"
        f"version               = {version}\r\n"
        f"checkport             = false\r\n"
        f"changelog             = 2.1.6 baseline；\r\n"
        f"checksum              = {hashlib.md5(app_tgz).hexdigest()}\r\n"
    ).encode("utf-8")


def base_payloads() -> dict[str, bytes]:
    df, compose = make_df_compose()
    payloads = {
        name: (f"payload:{name}".encode("utf-8") if ttype == tarfile.REGTYPE else b"")
        for name, ttype, *_ in INNER_SPEC
    }
    payloads["docker/Dockerfile"] = b"ARG TARGETARCH\nFROM scratch\nENTRYPOINT [\"/launcher\"]\n"
    payloads["docker/docker-compose.yaml"] = b"image: openremote-gateway-server:2.1.3\r\n"
    payloads["ui/config"] = b'gatewayPrefix: "/app/openremote"\ngatewaySocket: "app.sock"\n'
    payloads["docker/bin/open-remote-linux-amd64"] = make_elf(62, size=17035426, tag=b"OLD")
    payloads["docker/bin/open-remote-linux-arm64"] = make_elf(183, size=15663266, tag=b"OLD")
    assert payloads["docker/Dockerfile"] != df
    assert payloads["docker/docker-compose.yaml"] != compose
    return payloads


def write_fpk(path: Path, outer_payloads: dict[str, bytes]) -> None:
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.PAX_FORMAT) as tf:
        for name, ttype, mode, uid, gid, mtime in OUTER_SPEC:
            info = tarfile.TarInfo(name)
            info.type = ttype
            info.mode = mode
            info.uid = uid
            info.gid = gid
            info.mtime = mtime
            data = outer_payloads.get(name, b"") if ttype == tarfile.REGTYPE else b""
            info.size = len(data)
            tf.addfile(info, io.BytesIO(data) if ttype == tarfile.REGTYPE else None)
    path.write_bytes(gzip.compress(buf.getvalue(), compresslevel=6, mtime=0))


def make_fixture_fpk(path: Path) -> dict[str, bytes]:
    """Write a 20+20 member baseline-shaped FPK; return its inner payload map."""
    inner = base_payloads()
    raw_inner = make_tar(INNER_SPEC, inner)
    app_tgz = gzip.compress(raw_inner, compresslevel=6, mtime=0)
    outer_payloads = {
        name: (f"outer:{name}".encode("utf-8") if ttype == tarfile.REGTYPE else b"")
        for name, ttype, *_ in OUTER_SPEC
    }
    outer_payloads["app.tgz"] = app_tgz
    outer_payloads["manifest"] = make_manifest(app_tgz)
    write_fpk(path, outer_payloads)
    return inner


def read_members(fp: Path, inner: bool = False) -> list[tuple[tarfile.TarInfo, bytes]]:
    with tarfile.open(fp, "r:gz") as tf:
        outer = [(copy.copy(m), tf.extractfile(m).read() if m.isfile() else b"") for m in tf.getmembers()]
    if not inner:
        return outer
    app_tgz = dict((m.name, b) for m, b in outer)["app.tgz"]
    assert app_tgz.startswith(b"\x1f\x8b")
    raw = gzip.decompress(app_tgz)
    assert not raw.startswith(b"\x1f\x8b"), "inner tar must be plain tar, not double gzip"
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as tf:
        return [(copy.copy(m), tf.extractfile(m).read() if m.isfile() else b"") for m in tf.getmembers()]


def tarinfo_fields(info: tarfile.TarInfo) -> tuple:
    return (
        info.name, info.type, info.uid, info.gid, info.mode,
        info.mtime, info.uname, info.gname, info.devmajor, info.devminor, info.linkname,
    )


def elf_machine(data: bytes) -> tuple[bytes, int]:
    return data[:4], struct.unpack_from("<H", data, 18)[0]


class PackageNasFpkTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="fpk-test-")
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        self.base = self.dir / "baseline.fpk"
        self.base_inner = make_fixture_fpk(self.base)
        self.dockerfile, self.compose = make_df_compose()
        self.amd64 = make_elf(62, size=4096, tag=b"AMD")
        self.arm64 = make_elf(183, size=8192, tag=b"ARM")
        self.overrides = {
            "docker/bin/open-remote-linux-amd64": self.amd64,
            "docker/bin/open-remote-linux-arm64": self.arm64,
            "docker/Dockerfile": self.dockerfile,
            "docker/docker-compose.yaml": self.compose,
        }
        self.out = self.dir / "candidate.fpk"

    def do_repack(self, out: Path | None = None) -> Path:
        target = out or self.out
        pack.repack(self.base, target, VERSION, CHANGELOG, self.overrides)
        return target

    def test_repack_replaces_exactly_four_inner_members_and_keeps_all_metadata(self) -> None:
        out = self.do_repack()
        in_outer = read_members(self.base)
        out_outer = read_members(out)
        self.assertEqual(len(out_outer), 20)
        for (i_info, i_payload), (o_info, o_payload) in zip(in_outer, out_outer):
            self.assertEqual(tarinfo_fields(i_info), tarinfo_fields(o_info))
            if i_info.name == "app.tgz":
                self.assertNotEqual(i_payload, o_payload)
            elif i_info.name == "manifest":
                self.assertEqual(o_payload.count(b"\r\n"), i_payload.count(b"\r\n"))
            else:
                self.assertEqual(i_payload, o_payload, f"outer member {i_info.name} changed")

        in_inner = read_members(self.base, inner=True)
        out_inner = read_members(out, inner=True)
        self.assertEqual(len(out_inner), 20)
        self.assertEqual(len(in_inner), 20)
        for (i_info, i_payload), (o_info, o_payload) in zip(in_inner, out_inner):
            expect_size = (
                len(self.overrides[i_info.name]) if i_info.name in self.overrides else i_info.size
            )
            self.assertEqual(
                tarinfo_fields(i_info)[:4] + (i_info.mode, i_info.mtime, i_info.uname, i_info.gname),
                tarinfo_fields(o_info)[:4] + (o_info.mode, o_info.mtime, o_info.uname, o_info.gname),
                f"TarInfo metadata changed on {i_info.name}",
            )
            self.assertEqual(o_info.size, expect_size, f"size mismatch on {i_info.name}")
            if i_info.name in self.overrides:
                self.assertEqual(o_payload, self.overrides[i_info.name])
            else:
                self.assertEqual(
                    o_payload, i_payload, f"non-replaced inner member {i_info.name} changed"
                )

        # ELF architecture and non-hardcoded binary size.
        amd64 = dict((m.name, b) for m, b in out_inner)["docker/bin/open-remote-linux-amd64"]
        arm64 = dict((m.name, b) for m, b in out_inner)["docker/bin/open-remote-linux-arm64"]
        self.assertNotEqual(len(amd64), 17031330)
        self.assertEqual(elf_machine(amd64), (b"\x7fELF", 62))
        self.assertEqual(elf_machine(arm64), (b"\x7fELF", 183))

        manifest = dict((m.name, b) for m, b in out_outer)["manifest"]
        app_tgz = dict((m.name, b) for m, b in out_outer)["app.tgz"]
        self.assertIn(b"version               = 2.1.7\r\n", manifest)
        self.assertIn(CHANGELOG.encode("utf-8"), manifest)
        self.assertIn(f"checksum              = {hashlib.md5(app_tgz).hexdigest()}".encode(), manifest)

    def test_cli_requires_all_new_artifacts(self) -> None:
        df = self.dir / "Dockerfile"
        compose = self.dir / "docker-compose.yaml"
        amd = self.dir / "amd64"
        arm = self.dir / "arm64"
        df.write_bytes(self.dockerfile)
        compose.write_bytes(self.compose)
        amd.write_bytes(self.amd64)
        arm.write_bytes(self.arm64)
        base_args = ["--input", str(self.base), "--output", str(self.dir / "cli.fpk"),
                     "--version", VERSION, "--changelog", CHANGELOG]
        for missing, argv in [
            ("--binary-amd64", base_args + ["--binary-arm64", str(arm), "--dockerfile", str(df), "--compose", str(compose)]),
            ("--binary-arm64", base_args + ["--binary-amd64", str(amd), "--dockerfile", str(df), "--compose", str(compose)]),
            ("--dockerfile", base_args + ["--binary-amd64", str(amd), "--binary-arm64", str(arm), "--compose", str(compose)]),
            ("--compose", base_args + ["--binary-amd64", str(amd), "--binary-arm64", str(arm), "--dockerfile", str(df)]),
        ]:
            with self.assertRaises(SystemExit) as ctx:
                pack.main(argv)
            self.assertEqual(ctx.exception.code, 2)
            self.assertFalse((self.dir / "cli.fpk").exists(), f"output created despite missing {missing}")
        pack.main(base_args + ["--binary-amd64", str(amd), "--binary-arm64", str(arm),
                               "--dockerfile", str(df), "--compose", str(compose)])
        self.assertTrue((self.dir / "cli.fpk").is_file())

    def _tamper(self, edit_inner=None, edit_outer=None, resign: bool = True,
                double_gzip: bool = False) -> Path:
        """Build a tampered copy of the valid repacked FPK."""
        outer = read_members(self.out)
        outer_map = {m.name: (m, b) for m, b in outer}
        if edit_outer is not None:
            name, new_bytes = edit_outer
            info, _ = outer_map[name]
            outer_map[name] = (info, new_bytes)
        app_tgz = outer_map["app.tgz"][1]
        raw = gzip.decompress(app_tgz)
        with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as tf:
            inner = [(copy.copy(m), tf.extractfile(m).read() if m.isfile() else b"") for m in tf.getmembers()]
        if edit_inner is not None:
            name, new_bytes = edit_inner
            inner = [
                (m, new_bytes if m.name == name else b)
                for m, b in inner
            ]
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode="w", format=tarfile.PAX_FORMAT) as tf:
            for m, b in inner:
                nm = copy.copy(m)
                nm.size = len(b)
                tf.addfile(nm, io.BytesIO(b) if m.isfile() else None)
        new_app_tgz = gzip.compress(buf.getvalue(), compresslevel=6, mtime=0)
        if double_gzip:
            new_app_tgz = gzip.compress(new_app_tgz, compresslevel=6, mtime=0)
        outer_map["app.tgz"] = (outer_map["app.tgz"][0], new_app_tgz)
        manifest = outer_map["manifest"][1]
        if resign:
            manifest = pack.set_manifest_field(manifest, "checksum", hashlib.md5(new_app_tgz).hexdigest())
            outer_map["manifest"] = (outer_map["manifest"][0], manifest)
        tampered = self.dir / "tampered.fpk"
        write_fpk(tampered, {name: b for name, (_, b) in outer_map.items()})
        return tampered

    def test_check_rejects_binary_mismatch_with_passed_elf(self) -> None:
        self.do_repack()
        tampered = self._tamper(edit_inner=("docker/bin/open-remote-linux-amd64", make_elf(62, 4096, tag=b"XXX")))
        with self.assertRaises(pack.CheckError) as ctx:
            pack.self_check(self.base, tampered, VERSION, CHANGELOG, self.overrides)
        self.assertIn("check 5", str(ctx.exception))

    def test_check_rejects_wrong_elf_machine(self) -> None:
        bad = dict(self.overrides)
        bad["docker/bin/open-remote-linux-amd64"] = make_elf(183, size=4096)
        with self.assertRaises(pack.CheckError) as ctx:
            pack.repack(self.base, self.dir / "bad-elf.fpk", VERSION, CHANGELOG, bad)
        self.assertIn("e_machine", str(ctx.exception))

    def test_check_rejects_tampered_ui_config_even_with_valid_checksum(self) -> None:
        self.do_repack()
        tampered = self._tamper(edit_inner=("ui/config", b'gatewayPrefix: "/evil"\n'))
        with self.assertRaises(pack.CheckError) as ctx:
            pack.self_check(self.base, tampered, VERSION, CHANGELOG, self.overrides)
        self.assertIn("ui/config", str(ctx.exception))

    def test_check_rejects_checksum_mismatch(self) -> None:
        self.do_repack()
        tampered = self._tamper(edit_inner=("ui/config", b'gatewayPrefix: "/evil"\n'), resign=False)
        with self.assertRaises(pack.CheckError) as ctx:
            pack.self_check(self.base, tampered, VERSION, CHANGELOG, self.overrides)
        self.assertIn("check 3", str(ctx.exception))

    def test_check_rejects_outer_member_tamper(self) -> None:
        self.do_repack()
        tampered = self._tamper(edit_outer=("cmd/main", b"#!/bin/sh\nevil\n"))
        with self.assertRaises(pack.CheckError) as ctx:
            pack.self_check(self.base, tampered, VERSION, CHANGELOG, self.overrides)
        self.assertIn("check 4", str(ctx.exception))

    def test_check_rejects_double_gzip_inner(self) -> None:
        self.do_repack()
        tampered = self._tamper(double_gzip=True)
        with self.assertRaises(pack.CheckError) as ctx:
            pack.self_check(self.base, tampered, VERSION, CHANGELOG, self.overrides)
        self.assertIn("check 2", str(ctx.exception))

    @unittest.skipUnless(BASELINE_FPK.is_file(), "delivery 2.1.6 baseline FPK not present")
    def test_real_baseline_repack_without_hardcoded_size(self) -> None:
        df = (TEMPLATE_DIR / "Dockerfile").read_bytes()
        compose = (TEMPLATE_DIR / "docker-compose.yaml").read_bytes()
        overrides = {
            "docker/bin/open-remote-linux-amd64": make_elf(62, size=4096, tag=b"A"),
            "docker/bin/open-remote-linux-arm64": make_elf(183, size=8192, tag=b"B"),
            "docker/Dockerfile": df,
            "docker/docker-compose.yaml": compose,
        }
        out = self.dir / "real-baseline.fpk"
        pack.repack(BASELINE_FPK, out, VERSION, CHANGELOG, overrides)
        base_inner = dict((m.name, b) for m, b in read_members(BASELINE_FPK, inner=True))
        out_inner = dict((m.name, b) for m, b in read_members(out, inner=True))
        self.assertEqual(len(out_inner), 20)
        for name, payload in overrides.items():
            self.assertEqual(out_inner[name], payload)
        for name in ("ui/config", "config/privilege", "config/resource",
                     "docker/bin/launcher-amd64", "docker/bin/launcher-arm64"):
            self.assertEqual(out_inner[name], base_inner[name], f"{name} changed")


if __name__ == "__main__":
    unittest.main(verbosity=2)
