// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.

// VPN peer discovery for direct LAN/tailnet sessions: the pure helpers plus
// the platform implementation (local Tailscale CLI on desktop, none on web).
export 'lan_vpn_parse.dart';
export 'lan_vpn_stub.dart' if (dart.library.io) 'lan_vpn_io.dart';
