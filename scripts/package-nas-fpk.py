#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

"""Repack a fnOS (飞牛 NAS) FPK whose inner app.tgz is a plain tar.

The 2.1.3 FPK shipped with an uncompressed tar named ``app.tgz``; fnOS unpacks
``.tgz`` as gzip and rejects it with「解压 app.tgz 失败」. This script rewrites
only ``app.tgz`` (proper gzip) and ``manifest`` (version / changelog / checksum),
copying every other outer member verbatim, then runs 5 self-checks on the
result before publishing it.

Only Python stdlib is used. Future ``--build`` mode (assembling from the source
directory) is intentionally out of scope here; this is the repack mode only.

Example:
    python scripts/package-nas-fpk.py \
        --input OpenRemote-NAS-Server.fpk.broken \
        --output OpenRemote-NAS-Server.fpk \
        --version 2.1.4 \
        --changelog '2.1.4 修复安装失败（app.tgz 压缩格式错误），功能与 2.1.3 一致（飞牛账号一步登录、关闭邮箱注册）；'
"""

from __future__ import annotations

import argparse
import copy
import gzip
import hashlib
import io
import os
import re
import sys
import tarfile
import tempfile
from pathlib import Path

GZIP_MAGIC = b"\x1f\x8b"
EXPECTED_OUTER_MEMBERS = 20
EXPECTED_INNER_MEMBERS = 20
EXPECTED_AMD64_SIZE = 17031330
INNER_BINARIES = (
    "docker/bin/open-remote-linux-amd64",
    "docker/bin/open-remote-linux-arm64",
)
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
                copy.copy(m),
                tf.extractfile(m).read() if m.isfile() else b"",
            )
            for m in tf.getmembers()
        ]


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


def repack(
    input_path: Path,
    output_path: Path,
    version: str | None,
    changelog: str | None,
) -> None:
    outer = read_outer(input_path)
    by_name = {info.name: (info, payload) for info, payload in outer}
    if "app.tgz" not in by_name or "manifest" not in by_name:
        raise CheckError("input FPK lacks app.tgz or manifest")

    raw_inner_tar = inner_tar_bytes(by_name["app.tgz"][1])
    input_inner = read_inner_members(raw_inner_tar)
    for name in INNER_BINARIES:
        if name not in input_inner:
            raise CheckError(f"input inner tar lacks {name}")

    # gzip the inner tar first, then compute md5 over the gzipped bytes.
    new_app_tgz = gzip.compress(raw_inner_tar, compresslevel=6, mtime=0)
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
                new_info = copy.copy(info)
                if info.name == "app.tgz":
                    payload = new_app_tgz
                elif info.name == "manifest":
                    payload = new_manifest
                new_info.size = len(payload)
                tf.addfile(new_info, io.BytesIO(payload) if info.isfile() else None)

        self_check(input_path, tmp_path, version, changelog)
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
) -> None:
    """Run the 5 required self-checks; raise CheckError on the first failure."""
    in_outer = read_outer(input_path)
    out_outer = read_outer(output_path)

    # 1. Outer r:gz readable with expected member count.
    if len(out_outer) != EXPECTED_OUTER_MEMBERS:
        raise CheckError(
            f"check 1: outer member count {len(out_outer)} != {EXPECTED_OUTER_MEMBERS}"
        )
    print(f"[1/5] outer r:gz readable, {len(out_outer)} members: OK")

    out_map = {info.name: (info, payload) for info, payload in out_outer}
    if "app.tgz" not in out_map or "manifest" not in out_map:
        raise CheckError("check 1: output lacks app.tgz or manifest")
    app_tgz = out_map["app.tgz"][1]

    # 2. Inner app.tgz starts with gzip magic, r:gz readable, expected members.
    if not app_tgz.startswith(GZIP_MAGIC):
        raise CheckError(
            f"check 2: inner app.tgz magic {app_tgz[:2].hex()} != 1f8b"
        )
    with tarfile.open(fileobj=io.BytesIO(app_tgz), mode="r:gz") as tf:
        inner_infos = tf.getmembers()
        if len(inner_infos) != EXPECTED_INNER_MEMBERS:
            raise CheckError(
                f"check 2: inner member count {len(inner_infos)} != {EXPECTED_INNER_MEMBERS}"
            )
        out_inner = {
            m.name: tf.extractfile(m).read() if m.isfile() else b""
            for m in inner_infos
        }
    print(
        f"[2/5] inner app.tgz magic 1f8b, r:gz readable, {len(inner_infos)} members: OK"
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
    print(f"[3/5] manifest.checksum == md5(app.tgz) == {actual_checksum}: OK")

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
    print("[4/5] other outer members byte-identical; manifest only version/changelog/checksum: OK")

    # 5. Corrected check: inner binaries byte-identical to the input (broken) FPK's
    #    inner binaries, and amd64 == 17031330 B (contains 20d9ab8 SSO fix).
    in_map = {m.name: payload for m, payload in in_outer}
    in_inner = read_inner_members(inner_tar_bytes(in_map["app.tgz"]))
    for name in INNER_BINARIES:
        if out_inner.get(name) != in_inner.get(name):
            raise CheckError(f"check 5: inner binary {name} differs from input FPK")
    amd64 = out_inner[INNER_BINARIES[0]]
    if len(amd64) != EXPECTED_AMD64_SIZE:
        raise CheckError(
            f"check 5: inner amd64 size {len(amd64)} != {EXPECTED_AMD64_SIZE}"
        )
    details = ", ".join(
        f"{name.split('/')[-1]} {len(out_inner[name])} B md5={md5(out_inner[name])}"
        for name in INNER_BINARIES
    )
    print(f"[5/5] inner binaries match input FPK (amd64 {EXPECTED_AMD64_SIZE} B): {details}: OK")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, type=Path, help="broken FPK input")
    parser.add_argument("--output", required=True, type=Path, help="repacked FPK output")
    parser.add_argument("--version", default=None, help="new manifest version (e.g. 2.1.4)")
    parser.add_argument("--changelog", default=None, help="changelog entry to prepend")
    args = parser.parse_args(argv)

    if not args.input.is_file():
        print(f"ERROR: input not found: {args.input}", file=sys.stderr)
        return 2
    try:
        repack(args.input, args.output, args.version, args.changelog)
    except (CheckError, tarfile.TarError, OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
