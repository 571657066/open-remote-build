#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

"""Repack a fnOS (飞牛 NAS) FPK whose inner app.tgz is a plain tar.

The 2.1.3 FPK shipped with an uncompressed tar named ``app.tgz``; fnOS unpacks
``.tgz`` as gzip and rejects it with「解压 app.tgz 失败」. This script rewrites
only ``app.tgz`` (proper single-layer gzip of a plain tar) and ``manifest``
(version / changelog / checksum), copying every other outer member verbatim,
then runs 6 self-checks on the result before publishing it.

The inner tar is rewritten in place at the member level: only the four members
listed in ``INNER_REPLACED`` (two Linux ELF binaries, Dockerfile and compose)
are replaced by the newly built artifacts passed via CLI. All other inner
members (including ``ui/config``, ``config/*`` and the inert launcher binaries)
and every TarInfo field/order are preserved byte-for-byte from the input FPK.

Only Python stdlib is used. Future ``--build`` mode (assembling from the source
directory) is intentionally out of scope here; this is the repack mode only.

Example (2.1.7 pure-TCP NAS build):
    python scripts/package-nas-fpk.py \
        --input OpenRemote-NAS-Server.fpk \
        --output .scratch/tcp-relay-opt/OpenRemote-NAS-Server-2.1.7-候选-未对照线上基线.fpk \
        --version 2.1.7 \
        --changelog '2.1.7 纯 TCP 中转优化；' \
        --binary-amd64 .scratch/tcp-relay/bin/open-remote-linux-amd64 \
        --binary-arm64 .scratch/tcp-relay/bin/open-remote-linux-arm64 \
        --dockerfile deploy/nas-fpk/Dockerfile \
        --compose deploy/nas-fpk/docker-compose.yaml

Templates in deploy/nas-fpk/ use CRLF line endings (matching the 2.1.6 baseline
compose and staying stable under git core.autocrlf=true); the packaging and
self-check compare against the exact template file bytes.
"""

from __future__ import annotations

import argparse
import copy
import gzip
import hashlib
import io
import os
import re
import struct
import sys
import tarfile
import tempfile
from collections.abc import Mapping
from pathlib import Path

GZIP_MAGIC = b"\x1f\x8b"
ELF_MAGIC = b"\x7fELF"
EXPECTED_OUTER_MEMBERS = 20
EXPECTED_INNER_MEMBERS = 20
INNER_BINARIES = (
    "docker/bin/open-remote-linux-amd64",
    "docker/bin/open-remote-linux-arm64",
)
INNER_ELF_MACHINES = {
    "docker/bin/open-remote-linux-amd64": 62,   # EM_X86_64
    "docker/bin/open-remote-linux-arm64": 183,  # EM_AARCH64
}
INNER_TEMPLATES = (
    "docker/Dockerfile",
    "docker/docker-compose.yaml",
)
INNER_REPLACED = INNER_BINARIES + INNER_TEMPLATES
MANIFEST_MUTABLE_KEYS = (b"version", b"changelog", b"checksum")


class CheckError(RuntimeError):
    """A self-check failed; no output should be published."""


def md5(data: bytes) -> str:
    return hashlib.md5(data).hexdigest()


def read_outer(path: Path) -> list[tuple[tarfile.TarInfo, bytes]]:
    """Read all outer members (TarInfo copy + payload) from a gzip tar FPK."""
    with tarfile.open(path, "r:gz") as tf:
        return [
            (
                copy.deepcopy(m),
                tf.extractfile(m).read() if m.isfile() else b"",
            )
            for m in tf.getmembers()
        ]


def read_inner(path: Path) -> list[tuple[tarfile.TarInfo, bytes]]:
    """Read the outer and inner TarInfo lists plus payloads from an FPK.

    Asserts the inner app.tgz is a single gzip layer wrapping a plain tar.
    """
    outer = read_outer(path)
    by_name = {info.name: payload for info, payload in outer}
    if "app.tgz" not in by_name:
        raise CheckError("FPK lacks app.tgz")
    app_tgz = by_name["app.tgz"]
    if not app_tgz.startswith(GZIP_MAGIC):
        raise CheckError(f"check 2: inner app.tgz magic {app_tgz[:2].hex()} != 1f8b")
    raw_tar = gzip.decompress(app_tgz)
    if raw_tar.startswith(GZIP_MAGIC):
        raise CheckError("check 2: inner app.tgz is double-gzipped (not plain tar)")
    with tarfile.open(fileobj=io.BytesIO(raw_tar), mode="r:") as tf:
        inner = [
            (copy.deepcopy(m), tf.extractfile(m).read() if m.isfile() else b"")
            for m in tf.getmembers()
        ]
    return outer, inner


def inner_tar_bytes(app_tgz: bytes) -> bytes:
    """Return the uncompressed inner tar bytes, accepting plain tar or gzip."""
    if app_tgz.startswith(GZIP_MAGIC):
        return gzip.decompress(app_tgz)
    return app_tgz


def read_inner_members(raw_tar: bytes) -> dict[str, bytes]:
    with tarfile.open(fileobj=io.BytesIO(raw_tar), mode="r:") as tf:
        return {
            m.name: tf.extractfile(m).read() if m.isfile() else b""
            for m in tf.getmembers()
        }


def elf_machine(data: bytes) -> int:
    """Return the ELF e_machine field; raise CheckError for non-ELF/truncated data."""
    if len(data) < 20 or not data.startswith(ELF_MAGIC):
        raise CheckError("not an ELF binary (missing 7f454c46 magic)")
    return struct.unpack_from("<H", data, 18)[0]


def set_manifest_field(data: bytes, key: str, value: str) -> bytes:
    """Replace a single manifest field's value, preserving its line ending."""
    pattern = re.compile(
        rb"(?m)^(" + re.escape(key.encode("ascii")) + rb"[ \t]*=[ \t]*)([^\r\n]*)"
    )
    result, count = pattern.subn(
        lambda m: m.group(1) + value.encode("utf-8"), data, count=1
    )
    if count != 1:
        raise CheckError(f"manifest field {key!r} not found exactly once")
    return result


def prepend_changelog(data: bytes, entry: str) -> bytes:
    """Prepend a new changelog entry before the existing changelog value."""
    pattern = re.compile(rb"(?m)^(changelog[ \t]*=[ \t]*)([^\r\n]*)")
    result, count = pattern.subn(
        lambda m: m.group(1) + entry.encode("utf-8") + m.group(2), data, count=1
    )
    if count != 1:
        raise CheckError("manifest field 'changelog' not found exactly once")
    return result


def manifest_lines(data: bytes) -> list[bytes]:
    return data.splitlines(keepends=True)


def line_key(line: bytes) -> bytes:
    return line.split(b"=", 1)[0].strip() if b"=" in line else b""


def build_inner_tar(
    base_members: list[tuple[tarfile.TarInfo, bytes]],
    overrides: Mapping[str, bytes],
    tar_format: int = tarfile.PAX_FORMAT,
) -> bytes:
    """Serialize a plain tar, preserving member order and TarInfo metadata.

    Only regular-file members named in ``overrides`` get their payload replaced
    and their ``size`` updated; directories, ``.DS_Store`` and every other
    member are written verbatim. Never uses ``w:gz`` here: the result is a
    plain tar that the caller gzips exactly once.
    """
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tar_format) as tf:
        for info, payload in base_members:
            new_info = copy.deepcopy(info)
            if info.name in overrides:
                if not info.isfile():
                    raise CheckError(f"cannot override non-regular member {info.name}")
                payload = overrides[info.name]
                new_info.size = len(payload)
            tf.addfile(new_info, io.BytesIO(payload) if info.isfile() else None)
    return buf.getvalue()


def validate_overrides(overrides: Mapping[str, bytes]) -> None:
    """Validate that all four replacement artifacts are present and ELF-correct."""
    missing = [name for name in INNER_REPLACED if name not in overrides]
    if missing:
        raise CheckError("missing inner replacement artifacts: " + ", ".join(missing))
    for name, expected_machine in INNER_ELF_MACHINES.items():
        data = overrides[name]
        actual = elf_machine(data)
        if actual != expected_machine:
            raise CheckError(
                f"input ELF {name} e_machine {actual} != {expected_machine}"
            )


def repack(
    input_path: Path,
    output_path: Path,
    version: str | None,
    changelog: str | None,
    overrides: Mapping[str, bytes],
) -> None:
    validate_overrides(overrides)
    outer = read_outer(input_path)
    by_name = {info.name: (info, payload) for info, payload in outer}
    if "app.tgz" not in by_name or "manifest" not in by_name:
        raise CheckError("input FPK lacks app.tgz or manifest")

    raw_inner_tar = inner_tar_bytes(by_name["app.tgz"][1])
    with tarfile.open(fileobj=io.BytesIO(raw_inner_tar), mode="r:") as tf:
        base_inner = [
            (copy.deepcopy(m), tf.extractfile(m).read() if m.isfile() else b"")
            for m in tf.getmembers()
        ]
        tar_format = tf.format
    base_names = {info.name for info, _ in base_inner}
    for name in INNER_REPLACED:
        if name not in base_names:
            raise CheckError(f"input inner tar lacks {name}")

    # Plain tar -> single gzip layer, then compute md5 over the gzipped bytes.
    new_raw_tar = build_inner_tar(base_inner, overrides, tar_format)
    new_app_tgz = gzip.compress(new_raw_tar, compresslevel=6, mtime=0)
    new_manifest = by_name["manifest"][1]
    if version is not None:
        new_manifest = set_manifest_field(new_manifest, "version", version)
    if changelog is not None:
        new_manifest = prepend_changelog(new_manifest, changelog)
    new_manifest = set_manifest_field(new_manifest, "checksum", md5(new_app_tgz))

    output_path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(
        prefix=".repack-", suffix=".fpk", dir=str(output_path.parent)
    )
    os.close(fd)
    tmp_path = Path(tmp_name)
    try:
        with tarfile.open(tmp_path, "w:gz") as tf:
            for info, payload in outer:
                new_info = copy.deepcopy(info)
                if info.name == "app.tgz":
                    payload = new_app_tgz
                elif info.name == "manifest":
                    payload = new_manifest
                new_info.size = len(payload)
                tf.addfile(new_info, io.BytesIO(payload) if info.isfile() else None)

        self_check(input_path, tmp_path, version, changelog, overrides)
        os.replace(tmp_path, output_path)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise

    print(f"[OK] repacked: {output_path} ({output_path.stat().st_size} B)")


def self_check(
    input_path: Path,
    output_path: Path,
    version: str | None,
    changelog: str | None,
    overrides: Mapping[str, bytes],
) -> None:
    """Run the 6 required self-checks; raise CheckError on the first failure."""
    validate_overrides(overrides)
    in_outer, in_inner = read_inner(input_path)
    out_outer, out_inner = read_inner(output_path)

    # 1. Outer r:gz readable with expected member count.
    if len(out_outer) != EXPECTED_OUTER_MEMBERS:
        raise CheckError(
            f"check 1: outer member count {len(out_outer)} != {EXPECTED_OUTER_MEMBERS}"
        )
    print(f"[1/6] outer r:gz readable, {len(out_outer)} members: OK")

    out_map = {info.name: (info, payload) for info, payload in out_outer}
    if "app.tgz" not in out_map or "manifest" not in out_map:
        raise CheckError("check 1: output lacks app.tgz or manifest")
    app_tgz = out_map["app.tgz"][1]

    # 2. Inner app.tgz starts with gzip magic, decompresses to plain tar
    #    (not a second gzip layer), r: readable with expected members.
    raw_inner = gzip.decompress(app_tgz)
    if raw_inner.startswith(GZIP_MAGIC):
        raise CheckError("check 2: inner app.tgz is double-gzipped")
    if len(out_inner) != EXPECTED_INNER_MEMBERS:
        raise CheckError(
            f"check 2: inner member count {len(out_inner)} != {EXPECTED_INNER_MEMBERS}"
        )
    print(
        f"[2/6] inner app.tgz magic 1f8b, single gzip layer, plain tar, "
        f"{len(out_inner)} members: OK"
    )

    # 3. End-to-end manifest.checksum == md5(app.tgz) from the output FPK.
    manifest = out_map["manifest"][1]
    checksum_match = re.search(
        rb"(?m)^checksum[ \t]*=[ \t]*([0-9a-fA-F]{32})[ \t]*\r?$", manifest
    )
    if not checksum_match:
        raise CheckError("check 3: manifest.checksum not found")
    expected_checksum = checksum_match.group(1).decode("ascii")
    actual_checksum = md5(app_tgz)
    if expected_checksum != actual_checksum:
        raise CheckError(
            f"check 3: manifest.checksum {expected_checksum} != md5(app.tgz) {actual_checksum}"
        )
    if version is not None:
        vm = re.search(rb"(?m)^version[ \t]*=[ \t]*([^\r\n]*)", manifest)
        if not vm or vm.group(1).decode("utf-8") != version:
            raise CheckError(f"check 3: manifest.version != {version}")
    if changelog is not None and changelog.encode("utf-8") not in manifest:
        raise CheckError("check 3: manifest.changelog lacks new entry")
    print(f"[3/6] manifest.checksum == md5(app.tgz) == {actual_checksum}: OK")

    # 4. All outer members except app.tgz / manifest are byte-identical to input;
    #    manifest differs only on version / changelog / checksum.
    if len(in_outer) != len(out_outer):
        raise CheckError("check 4: outer member count changed")
    for (in_info, in_payload), (out_info, out_payload) in zip(in_outer, out_outer):
        if in_info.name != out_info.name or in_info.type != out_info.type:
            raise CheckError("check 4: outer member list/type changed")
        for attr in ("uid", "gid", "mtime", "mode", "uname", "gname"):
            if getattr(in_info, attr) != getattr(out_info, attr):
                raise CheckError(f"check 4: TarInfo.{attr} changed on {in_info.name}")
        if in_info.name == "app.tgz":
            continue
        if in_info.name == "manifest":
            in_lines = manifest_lines(in_payload)
            out_lines = manifest_lines(out_payload)
            if len(in_lines) != len(out_lines):
                raise CheckError("check 4: manifest line count changed")
            for a, b in zip(in_lines, out_lines):
                if a == b:
                    continue
                key = line_key(a)
                if key not in MANIFEST_MUTABLE_KEYS or line_key(b) != key:
                    raise CheckError(f"check 4: unexpected manifest change on {key!r}")
            continue
        if in_payload != out_payload:
            raise CheckError(f"check 4: outer member {in_info.name} changed")
    print("[4/6] other outer members byte-identical; manifest only version/changelog/checksum: OK")

    # 5. Inner binaries match the newly built ELF artifacts with correct
    #    e_machine (62/183); Dockerfile and compose match the passed templates.
    out_inner_map = {info.name: payload for info, payload in out_inner}
    for name in INNER_REPLACED:
        actual = out_inner_map.get(name)
        if actual != overrides[name]:
            raise CheckError(f"check 5: inner member {name} differs from passed artifact")
    for name, expected_machine in INNER_ELF_MACHINES.items():
        actual_machine = elf_machine(out_inner_map[name])
        if actual_machine != expected_machine:
            raise CheckError(
                f"check 5: inner {name} e_machine {actual_machine} != {expected_machine}"
            )
    details = ", ".join(
        f"{name.split('/')[-1]} {len(out_inner_map[name])} B md5={md5(out_inner_map[name])}"
        for name in INNER_BINARIES
    )
    print(f"[5/6] inner binaries/templates match new artifacts (ELF 62/183): {details}: OK")

    # 6. Inner diff: TarInfo order/metadata unchanged (except size of replaced
    #    members) and every non-replaced member (ui/config, config/*, launcher
    #    binaries, .DS_Store, ...) byte-identical to the baseline FPK.
    if len(in_inner) != len(out_inner):
        raise CheckError("check 6: inner member count changed")
    for (in_info, in_payload), (out_info, out_payload) in zip(in_inner, out_inner):
        if in_info.name != out_info.name or in_info.type != out_info.type:
            raise CheckError("check 6: inner member list/type changed")
        for attr in ("uid", "gid", "mtime", "mode", "uname", "gname",
                     "devmajor", "devminor", "linkname"):
            if getattr(in_info, attr) != getattr(out_info, attr):
                raise CheckError(f"check 6: inner TarInfo.{attr} changed on {in_info.name}")
        if in_info.name in INNER_REPLACED:
            expected_size = len(overrides[in_info.name])
            if out_info.size != expected_size:
                raise CheckError(
                    f"check 6: inner TarInfo.size {out_info.size} != {expected_size} on {in_info.name}"
                )
        else:
            if out_info.size != in_info.size:
                raise CheckError(f"check 6: inner TarInfo.size changed on {in_info.name}")
            if in_payload != out_payload:
                raise CheckError(f"check 6: inner member {in_info.name} changed")
    print("[6/6] inner TarInfo order/metadata and all non-replaced members byte-identical: OK")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--input", required=True, type=Path, help="baseline FPK input")
    parser.add_argument("--output", required=True, type=Path, help="repacked FPK output")
    parser.add_argument("--version", default=None, help="new manifest version (e.g. 2.1.7)")
    parser.add_argument("--changelog", default=None, help="changelog entry to prepend")
    parser.add_argument("--binary-amd64", required=True, type=Path,
                        help="new Linux amd64 ELF (replaces docker/bin/open-remote-linux-amd64)")
    parser.add_argument("--binary-arm64", required=True, type=Path,
                        help="new Linux arm64 ELF (replaces docker/bin/open-remote-linux-arm64)")
    parser.add_argument("--dockerfile", required=True, type=Path,
                        help="new Dockerfile template (replaces docker/Dockerfile)")
    parser.add_argument("--compose", required=True, type=Path,
                        help="new compose template (replaces docker/docker-compose.yaml)")
    args = parser.parse_args(argv)

    if not args.input.is_file():
        print(f"ERROR: input not found: {args.input}", file=sys.stderr)
        return 2
    for label, path in (
        ("--binary-amd64", args.binary_amd64),
        ("--binary-arm64", args.binary_arm64),
        ("--dockerfile", args.dockerfile),
        ("--compose", args.compose),
    ):
        if not path.is_file():
            print(f"ERROR: {label} artifact not found: {path}", file=sys.stderr)
            return 2
    overrides = {
        "docker/bin/open-remote-linux-amd64": args.binary_amd64.read_bytes(),
        "docker/bin/open-remote-linux-arm64": args.binary_arm64.read_bytes(),
        "docker/Dockerfile": args.dockerfile.read_bytes(),
        "docker/docker-compose.yaml": args.compose.read_bytes(),
    }
    try:
        repack(args.input, args.output, args.version, args.changelog, overrides)
    except (CheckError, tarfile.TarError, OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
