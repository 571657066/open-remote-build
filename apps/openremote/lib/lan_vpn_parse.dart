// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.

// Pure helpers for reaching a paired peer over Tailscale/ZeroTier without the
// account server: the LAN helper's stable port sequence and the parsing of
// the local `tailscale status --json` output. No dart:io here so the web build
// can still import the barrel.

import 'dart:convert';

/// Stable TCP ports for the LAN helper of [deviceId]. Must match
/// `hostPortCandidates` in internal/lan/node.go (FNV-1a 32-bit of the id,
/// 47000..47999, three consecutive candidates, wrap at 47999).
List<int> lanPortCandidates(String deviceId) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(deviceId)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  final base = 47000 + hash % 1000;
  return [for (var i = 0; i < 3; i++) 47000 + (base - 47000 + i) % 1000];
}

final _ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');

bool _isIpv4(String raw) {
  final m = _ipv4.firstMatch(raw.trim());
  if (m == null) return false;
  for (var i = 1; i <= 4; i++) {
    final v = int.parse(m.group(i)!);
    if (v > 255) return false;
  }
  return true;
}

/// Online, desktop peers from `tailscale status --json`: their first IPv4
/// tailnet address and whether Tailscale reports the path as relayed through a
/// DERP server (no direct endpoint `CurAddr` and a DERP region in `Relay`).
/// Phones are skipped because they are not hosts.
List<({String ip, bool relayed})> tailnetPeerRoutesFromStatus(String json) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    return const [];
  }
  if (decoded is! Map) return const [];
  final peers = decoded['Peer'];
  if (peers is! Map) return const [];
  final result = <({String ip, bool relayed})>[];
  final seen = <String>{};
  for (final peer in peers.values) {
    if (peer is! Map) continue;
    if (peer['Online'] != true) continue;
    final os = peer['OS'];
    if (os == 'android' || os == 'ios') continue;
    final ips = peer['TailscaleIPs'];
    if (ips is! List) continue;
    String? ipv4;
    for (final ip in ips) {
      if (ip is String && _isIpv4(ip)) {
        ipv4 = ip.trim();
        break;
      }
    }
    if (ipv4 == null || !seen.add(ipv4)) continue;
    final cur = peer['CurAddr'];
    final relay = peer['Relay'];
    final relayed =
        (cur is! String || cur.isEmpty) && relay is String && relay.isNotEmpty;
    result.add((ip: ipv4, relayed: relayed));
  }
  return result;
}

/// Online, desktop peers' IPv4 tailnet addresses (see [tailnetPeerRoutesFromStatus]).
List<String> tailnetPeersFromStatus(String json) =>
    [for (final peer in tailnetPeerRoutesFromStatus(json)) peer.ip];
