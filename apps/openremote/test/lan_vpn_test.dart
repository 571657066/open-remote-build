// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/lan_vpn_parse.dart';

/// `tailscale status --json` as printed by the local CLI: one machine here and
/// peers that must and must not become VPN session targets.
const _status = '''
{
  "Version": "1.66.0",
  "Self": {
    "HostName": "this-pc",
    "OS": "windows",
    "Online": true,
    "TailscaleIPs": ["100.64.0.1", "fd7a:115c:a1e0::1"]
  },
  "Peer": {
    "key-desktop": {
      "HostName": "office-pc",
      "OS": "windows",
      "Online": true,
      "TailscaleIPs": ["fd7a:115c:a1e0::2", "100.64.0.2"]
    },
    "key-offline": {
      "HostName": "sleeping-pc",
      "OS": "linux",
      "Online": false,
      "TailscaleIPs": ["100.64.0.3"]
    },
    "key-android": {
      "HostName": "pixel",
      "OS": "android",
      "Online": true,
      "TailscaleIPs": ["100.64.0.4"]
    },
    "key-ios": {
      "HostName": "iphone",
      "OS": "ios",
      "Online": true,
      "TailscaleIPs": ["100.64.0.5"]
    },
    "key-mac": {
      "HostName": "studio",
      "OS": "macOS",
      "Online": true,
      "TailscaleIPs": ["100.64.0.6", "100.64.0.7"]
    },
    "key-v6-only": {
      "HostName": "v6-only",
      "OS": "linux",
      "Online": true,
      "TailscaleIPs": ["fd7a:115c:a1e0::8"]
    },
    "key-no-ip": {
      "HostName": "no-address",
      "OS": "linux",
      "Online": true
    },
    "key-junk-ip": {
      "HostName": "junk-address",
      "OS": "linux",
      "Online": true,
      "TailscaleIPs": ["not-an-ip", "100.64.0.300"]
    }
  }
}
''';

void main() {
  group('lanPortCandidates', () {
    test('matches the helper hostPortCandidates vectors', () {
      // Same three vectors as TestHostPortCandidates in internal/lan/node.go:
      // the Dart side must derive the peer's helper port identically.
      expect(lanPortCandidates('d134c835bbaa42e6331bc10d4989dfce'), [
        47122,
        47123,
        47124,
      ]);
      expect(lanPortCandidates('0123456789abcdef0123456789abcdef'), [
        47325,
        47326,
        47327,
      ]);
      expect(lanPortCandidates('abcdefabcdefabcdefabcdefabcdefab'), [
        47697,
        47698,
        47699,
      ]);
    });

    test('wraps from 47999 back to 47000', () {
      // FNV-1a 32-bit of "wrap2831" lands on the last slot of the range.
      expect(lanPortCandidates('wrap2831'), [47999, 47000, 47001]);
    });

    test('returns three unique consecutive ports inside 47000..47999', () {
      const ids = [
        '',
        '00000000000000000000000000000000',
        'ffffffffffffffffffffffffffffffff',
        'd134c835bbaa42e6331bc10d4989dfce',
        'wrap2831',
        '设备-01',
      ];
      for (final id in ids) {
        final ports = lanPortCandidates(id);
        expect(ports, hasLength(3), reason: id);
        for (final port in ports) {
          expect(port, inInclusiveRange(47000, 47999), reason: id);
        }
        expect(ports.toSet(), hasLength(3), reason: id);
        for (var i = 1; i < ports.length; i++) {
          expect(
            ports[i],
            47000 + (ports[i - 1] - 47000 + 1) % 1000,
            reason: '$id is not consecutive: $ports',
          );
        }
      }
    });

    test('is stable for the same id', () {
      const id = 'd134c835bbaa42e6331bc10d4989dfce';
      expect(lanPortCandidates(id), lanPortCandidates(id));
    });
  });

  group('tailnetPeersFromStatus', () {
    test('keeps the first IPv4 of each online desktop peer only', () {
      expect(tailnetPeersFromStatus(_status), [
        '100.64.0.2', // windows desktop; IPv6 listed first is skipped
        '100.64.0.6', // macOS desktop; second IPv4 is not a second target
      ]);
    });

    test('ignores this machine, phones, offline and address-less peers', () {
      final peers = tailnetPeersFromStatus(_status);
      expect(peers, isNot(contains('100.64.0.1')), reason: 'Self is not a peer');
      expect(peers, isNot(contains('100.64.0.3')), reason: 'offline');
      expect(peers, isNot(contains('100.64.0.4')), reason: 'android');
      expect(peers, isNot(contains('100.64.0.5')), reason: 'ios');
      expect(peers, hasLength(2));
    });

    test('returns nothing for malformed or peer-less output', () {
      for (final raw in [
        '',
        'not json',
        '[]',
        'null',
        '{"Peer": []}',
        '{"Peer": "nope"}',
        '{"Peer": {"k": "not a map"}}',
        '{"Peer": {"k": {"Online": true}}}',
        '{"Peer": {"k": {"Online": true, "OS": "linux", "TailscaleIPs": "100.64.0.9"}}}',
        '{"Self": {"Online": true, "TailscaleIPs": ["100.64.0.1"]}}',
      ]) {
        expect(tailnetPeersFromStatus(raw), isEmpty, reason: raw);
      }
    });

    test('skips a peer whose only addresses are unusable', () {
      expect(
        tailnetPeersFromStatus(
          '{"Peer": {"a": {"Online": true, "OS": "linux", '
          '"TailscaleIPs": ["not-an-ip", "100.64.0.300", 42]}, '
          '"b": {"Online": true, "OS": "linux", "TailscaleIPs": ["100.64.1.5"]}}}',
        ),
        ['100.64.1.5'],
      );
    });
  });

  group('tailnetPeerRoutesFromStatus', () {
    test('marks peers without a direct endpoint and with a Relay region as relayed', () {
      const json = '''
{"Peer": {
  "a": {"Online": true, "OS": "windows", "TailscaleIPs": ["100.64.0.2"], "CurAddr": "", "Relay": "hkg"},
  "b": {"Online": true, "OS": "windows", "TailscaleIPs": ["100.64.0.3"], "CurAddr": "1.2.3.4:41641", "Relay": ""},
  "c": {"Online": false, "OS": "windows", "TailscaleIPs": ["100.64.0.4"], "CurAddr": "", "Relay": "hkg"}
}}''';
      final routes = tailnetPeerRoutesFromStatus(json);
      expect(routes.length, 2);
      expect(routes[0].ip, '100.64.0.2');
      expect(routes[0].relayed, isTrue);
      expect(routes[1].ip, '100.64.0.3');
      expect(routes[1].relayed, isFalse);
    });

    test('peers without relay fields are treated as direct', () {
      final routes = tailnetPeerRoutesFromStatus(_status);
      expect(routes, isNotEmpty);
      expect(routes.every((p) => !p.relayed), isTrue);
    });
  });
}
