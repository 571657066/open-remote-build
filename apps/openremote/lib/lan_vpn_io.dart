// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.

import 'dart:convert';
import 'dart:io';

import 'lan_vpn_parse.dart';

/// Runs the local Tailscale CLI (read-only `status --json`) and returns the
/// online desktop peers' IPv4 tailnet addresses. Empty when Tailscale is not
/// installed or not logged in; never throws.
Future<List<String>> tailnetPeerAddresses({
  Duration timeout = const Duration(seconds: 3),
}) async {
  final out = await _tailscaleStatus(timeout: timeout);
  return out == null ? const [] : tailnetPeersFromStatus(out);
}

/// Whether Tailscale currently relays [address] (a tailnet IPv4 or `ip:port`)
/// instead of reaching the peer directly. Null when the peer or Tailscale
/// itself is not available, so callers can keep their default ordering.
Future<bool?> tailnetPeerRelayed(
  String address, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final host = address.trim().split(':').first;
  final out = await _tailscaleStatus(timeout: timeout);
  if (out == null) return null;
  for (final peer in tailnetPeerRoutesFromStatus(out)) {
    if (peer.ip == host) return peer.relayed;
  }
  return null;
}

Future<String?> _tailscaleStatus({required Duration timeout}) async {
  for (final exe in _tailscaleExecutables()) {
    try {
      final result = await Process.run(
        exe,
        const ['status', '--json'],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(timeout);
      if (result.exitCode != 0) continue;
      final out = result.stdout;
      if (out is! String || out.isEmpty) continue;
      return out;
    } catch (_) {
      // Not installed at this path, timed out, or blocked: try the next one.
    }
  }
  return null;
}

List<String> _tailscaleExecutables() {
  if (Platform.isWindows) {
    const candidates = [
      r'C:\Program Files\Tailscale\tailscale.exe',
      r'C:\Program Files (x86)\Tailscale\tailscale.exe',
    ];
    return [
      for (final path in candidates)
        if (File(path).existsSync()) path,
      'tailscale.exe',
    ];
  }
  if (Platform.isMacOS) {
    const candidates = [
      '/Applications/Tailscale.app/Contents/MacOS/Tailscale',
      '/usr/local/bin/tailscale',
      '/opt/homebrew/bin/tailscale',
    ];
    return [
      for (final path in candidates)
        if (File(path).existsSync()) path,
      'tailscale',
    ];
  }
  return const ['tailscale'];
}
