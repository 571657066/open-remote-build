// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart' show ORRemote;
import 'package:openremote_ui/openremote_ui.dart';

import 'mock.dart';
import 'lan_vpn.dart';
import 'state.dart';
import 'strings.dart';

/// The four connection tiers offered when starting a remote session.
/// Direct tiers use the independent, account-free LAN/tailnet path
/// (`lan:` token on the loopback helper) and never touch the account server.
enum ConnectionMode { lan, tailscale, zerotier, relay }

/// Fastest direct route first; account relay is always last.
const List<ConnectionMode> directPriorityOrder = [
  ConnectionMode.lan,
  ConnectionMode.tailscale,
  ConnectionMode.zerotier,
];

extension ConnectionModeX on ConnectionMode {
  bool get isDirect => this != ConnectionMode.relay;

  String label(S s) => switch (this) {
    ConnectionMode.lan => s.connectionLanDirect,
    ConnectionMode.tailscale => s.connectionTailscaleDirect,
    ConnectionMode.zerotier => s.connectionZeroTierDirect,
    ConnectionMode.relay => s.connectionNasRelay,
  };

  String detail(S s) => isDirect ? s.connectionDirectHint : s.connectionRelayHint;
}

/// Kind of a local IPv4 adapter reported by the native probe.
enum NetworkKind { lan, tailscale, zerotier }

/// One enabled, non-loopback IPv4 adapter on this machine.
class NetworkInterfaceInfo {
  const NetworkInterfaceInfo({
    required this.name,
    required this.address,
    required this.kind,
  });

  final String name;
  final String address;
  final NetworkKind kind;

  @override
  bool operator ==(Object other) =>
      other is NetworkInterfaceInfo &&
      other.name == name &&
      other.address == address &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(name, address, kind);

  static NetworkInterfaceInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'], address = raw['address'], kind = raw['kind'];
    if (name is! String || address is! String || kind is! String) return null;
    if (_parseIpv4(address) == null) return null;
    final parsedKind = switch (kind) {
      'lan' => NetworkKind.lan,
      'tailscale' => NetworkKind.tailscale,
      'zerotier' => NetworkKind.zerotier,
      _ => null,
    };
    if (parsedKind == null) return null;
    return NetworkInterfaceInfo(name: name, address: address, kind: parsedKind);
  }
}

List<int>? _parseIpv4(String raw) {
  final host = raw.trim().split(':').first;
  final parts = host.split('.');
  if (parts.length != 4) return null;
  final octets = <int>[];
  for (final part in parts) {
    final value = int.tryParse(part);
    if (value == null || value < 0 || value > 255) return null;
    octets.add(value);
  }
  return octets;
}

bool _isTailnet(List<int> o) => o[0] == 100 && o[1] >= 64 && o[1] <= 127;

/// Matches the peer's LAN address against the *kind-labelled* local adapters
/// instead of guessing ZeroTier vs LAN from RFC1918 ranges alone.
///
/// Specificity: exact /24 match of a LAN or ZeroTier adapter beats the shared
/// /16 fallback; Tailscale's dedicated 100.64.0.0/10 range is matched against
/// a Tailscale adapter. Returns null when no labelled adapter covers [peerAddress].
ConnectionMode? directModeForAddress(
  String? peerAddress,
  List<NetworkInterfaceInfo> interfaces,
) {
  final peer = peerAddress == null ? null : _parseIpv4(peerAddress);
  if (peer == null) return null;
  var best = (specificity: 0, order: 99, mode: ConnectionMode.lan);
  for (final nic in interfaces) {
    final local = _parseIpv4(nic.address);
    if (local == null) continue;
    int specificity;
    if (nic.kind == NetworkKind.tailscale) {
      if (!_isTailnet(peer) || !_isTailnet(local)) continue;
      specificity = 10;
    } else if (local[0] == peer[0] && local[1] == peer[1] && local[2] == peer[2]) {
      specificity = 24;
    } else if (local[0] == peer[0] && local[1] == peer[1]) {
      specificity = 16;
    } else {
      continue;
    }
    final mode = switch (nic.kind) {
      NetworkKind.lan => ConnectionMode.lan,
      NetworkKind.tailscale => ConnectionMode.tailscale,
      NetworkKind.zerotier => ConnectionMode.zerotier,
    };
    final order = directPriorityOrder.indexOf(mode);
    if (specificity > best.specificity ||
        (specificity == best.specificity && order < best.order)) {
      best = (specificity: specificity, order: order, mode: mode);
    }
  }
  return best.specificity == 0 ? null : best.mode;
}

/// Computes the available connection tiers in direct-first order.
///
/// When the native adapter probe is absent (non-Windows, older helper or an
/// empty result), gracefully degrades to the two-tier `LAN direct / relay`
/// choice. A single available tier is returned as a one-element list so the
/// caller can enter the session without showing a dialog.
List<ConnectionMode> availableConnectionModes({
  required bool lanReachable,
  required bool relayAvailable,
  List<NetworkInterfaceInfo>? interfaces,
  String? peerAddress,
  bool tailscaleRelayed = false,
}) {
  final modes = <ConnectionMode>[];
  if (lanReachable) {
    final direct = interfaces == null || interfaces.isEmpty
        ? ConnectionMode.lan
        : directModeForAddress(peerAddress, interfaces) ?? ConnectionMode.lan;
    // A DERP-relayed Tailscale path goes through a server abroad and is often
    // slower than our own relay, so offer the relay first and keep the direct
    // tier selectable below it.
    if (direct == ConnectionMode.tailscale && tailscaleRelayed && relayAvailable) {
      modes
        ..add(ConnectionMode.relay)
        ..add(direct);
    } else {
      modes.add(direct);
    }
  }
  if (relayAvailable && !modes.contains(ConnectionMode.relay)) {
    modes.add(ConnectionMode.relay);
  }
  return modes;
}

const _nativeChannel = MethodChannel('openremote_native');

/// Read-only Windows adapter probe. Returns null on every other platform or
/// when the installed helper does not implement `networkInterfaces`.
Future<List<NetworkInterfaceInfo>?> probeNetworkInterfaces() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return null;
  try {
    final raw = await _nativeChannel.invokeListMethod<Object?>('networkInterfaces');
    if (raw == null) return null;
    final result = <NetworkInterfaceInfo>[];
    for (final item in raw) {
      final info = NetworkInterfaceInfo.fromJson(item);
      if (info != null) result.add(info);
    }
    return result;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  } catch (_) {
    return null;
  }
}

/// Detects the tiers available for [device] from both ends: the reachable LAN
/// peer address (paired/discovered) and this machine's labelled adapters.
Future<List<ConnectionMode>> availableConnectionModesFor(
  AppState g,
  MockDevice device, {
  List<NetworkInterfaceInfo>? interfaces,
  Future<bool?> Function(String address)? relayProbe,
}) async {
  if (device.remote == null || device.isThis) return const [];
  final lanReachable = g.supportsLan && g.lanReachable(device.id);
  final relayAvailable = ORRemote.viewerSupported &&
      !g.lanOnly(device.id) &&
      g.connected &&
      g.client.session != null &&
      g.client.device?.id != null &&
      g.client.server != null;
  if (!lanReachable) {
    return relayAvailable ? const [ConnectionMode.relay] : const [];
  }
  final native = interfaces ?? await probeNetworkInterfaces();
  final peerAddress =
      g.lan.paired[device.id]?.address ?? g.lan.seen[device.id]?.address;
  final base = availableConnectionModes(
    lanReachable: true,
    relayAvailable: relayAvailable,
    interfaces: native,
    peerAddress: peerAddress,
  );
  // Only a Tailscale-first direct tier can be a DERP-relayed path.
  if (peerAddress != null &&
      relayAvailable &&
      base.isNotEmpty &&
      base.first == ConnectionMode.tailscale &&
      base.contains(ConnectionMode.relay)) {
    final relayed = await (relayProbe ?? tailnetPeerRelayed)(peerAddress);
    if (relayed == true) {
      return [
        ConnectionMode.relay,
        for (final mode in base)
          if (mode != ConnectionMode.relay) mode,
      ];
    }
  }
  return base;
}

/// Returns the selected tier. `mode` is null when no route is available,
/// `cancelled` is true when the user dismissed the picker. When only one tier
/// is available it is returned directly without showing a dialog.
Future<({ConnectionMode? mode, bool cancelled})> chooseConnectionMode(
  BuildContext context,
  AppState g,
  MockDevice device, {
  List<NetworkInterfaceInfo>? interfaces,
}) async {
  final modes = await availableConnectionModesFor(
    g,
    device,
    interfaces: interfaces,
  );
  if (modes.isEmpty) return (mode: null, cancelled: false);
  if (modes.length == 1) return (mode: modes.single, cancelled: false);
  if (!context.mounted) return (mode: null, cancelled: true);
  final relayed = modes.length > 1 &&
          modes.first == ConnectionMode.relay &&
          modes.contains(ConnectionMode.tailscale)
      ? const {ConnectionMode.tailscale}
      : const <ConnectionMode>{};
  final picked = await ConnectionChoiceDialog.show(
    context,
    modes,
    relayedModes: relayed,
  );
  return (mode: picked, cancelled: picked == null);
}

/// Connection tier picker. [modes] must be in direct-first order; the first
/// item is highlighted as the fastest direct route. [relayedModes] lists tiers
/// whose detail is replaced with a "currently relayed" warning.
class ConnectionChoiceDialog extends StatefulWidget {
  const ConnectionChoiceDialog({
    super.key,
    required this.modes,
    this.relayedModes = const {},
  });

  final List<ConnectionMode> modes;
  final Set<ConnectionMode> relayedModes;

  static Future<ConnectionMode?> show(
    BuildContext context,
    List<ConnectionMode> modes, {
    Set<ConnectionMode> relayedModes = const {},
  }) {
    if (modes.length <= 1) {
      return Future.value(modes.isEmpty ? null : modes.single);
    }
    return showOUDialog<ConnectionMode>(
      context,
      builder: (_) =>
          ConnectionChoiceDialog(modes: modes, relayedModes: relayedModes),
    );
  }

  @override
  State<ConnectionChoiceDialog> createState() => _ConnectionChoiceDialogState();
}

class _ConnectionChoiceDialogState extends State<ConnectionChoiceDialog> {
  late ConnectionMode _selected = widget.modes.first;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    return ORDialog(
      title: s.connectionChoiceTitle,
      scrollBody: false,
      width: 420,
      closeTooltip: s.cancel,
      actions: [
        ORButton(
          label: s.cancel,
          variant: ORButtonVariant.secondary,
          onPressed: () => Navigator.pop(context),
        ),
        ORButton(
          label: s.connect,
          onPressed: () => Navigator.pop(context, _selected),
        ),
      ],
      child: ORListGroup(
        children: [
          for (final mode in widget.modes)
            ORListRow(
              title: mode.label(s),
              subtitle: widget.relayedModes.contains(mode)
                  ? s.connectionRelayedHint
                  : mode.detail(s),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (mode == widget.modes.first && mode.isDirect) ...[
                    Text(s.connectionFastest, style: t.caption.copyWith(color: c.accent)),
                    const SizedBox(width: ORSpace.xs),
                  ],
                  Icon(
                    mode == _selected
                        ? AppIcons.radioChecked
                        : AppIcons.radioUnchecked,
                    size: 20,
                    color: mode == _selected ? c.accent : c.textTertiary,
                  ),
                ],
              ),
              onTap: () => setState(() => _selected = mode),
            ),
        ],
      ),
    );
  }
}
