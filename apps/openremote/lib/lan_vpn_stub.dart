// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.

/// Online Tailscale peer IPv4 addresses, or an empty list (web).
Future<List<String>> tailnetPeerAddresses() async => const [];

/// Whether a Tailscale peer is DERP-relayed; unknown on web.
Future<bool?> tailnetPeerRelayed(String address) async => null;