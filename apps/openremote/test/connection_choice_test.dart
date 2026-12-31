// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/connection_choice.dart';
import 'package:openremote_app/lan_directory.dart';
import 'package:openremote_app/mock.dart';
import 'package:openremote_app/session_window.dart' show remoteTargetFor;
import 'package:openremote_app/state.dart';
import 'package:openremote_app/strings.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _peerId = 'b' * 32;
final _deviceId = 'a' * 32;

class _FakeClient extends OpenRemoteClient {
  _FakeClient({this.withAccount = true})
    : super(httpClient: MockClient((_) async => http.Response('{}', 404)));

  final bool withAccount;

  @override
  bool get signedIn => withAccount;

  @override
  Uri? get server => withAccount ? Uri.parse('https://enheng.shenzhuo.vip/') : null;

  @override
  StoredSession? get session => withAccount
      ? StoredSession(
          server: 'https://enheng.shenzhuo.vip/',
          user: 'alice@example.com',
          token: 'a' * 64,
          expires: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
        )
      : null;

  @override
  Future<List<RemoteDevice>> devices() async => [
    RemoteDevice(
      id: _peerId,
      name: 'Office',
      platform: 'windows',
      online: true,
      busy: false,
      accepts: true,
    ),
  ];

  @override
  Future<AccountInfo> account() async =>
      const AccountInfo(user: 'alice@example.com', devices: 1, deviceLimit: 8);
}

Future<AppState> _state({bool lanPaired = true, bool withAccount = true}) async {
  final client = _FakeClient(withAccount: withAccount);
  client.device = LocalDevice(id: _deviceId, name: 'Me', platform: 'windows');
  final state = AppState(appearance: ORAppearance(), client: client);
  if (lanPaired) {
    state.lan.origin = 'http://127.0.0.1:4567';
    final peer = LanPeer(_peerId, 'Office', 'windows', 'd' * 64)
      ..lastSeen = DateTime.now()
      ..address = '192.168.1.20:12345'
      ..trusted = true
      ..token = 'lan:${'0' * 60}';
    state.lan.paired[peer.id] = peer;
  }
  if (withAccount) await state.refreshDevices();
  return state;
}

MockDevice _device() => MockDevice(
  id: _peerId,
  name: 'Office',
  platform: ORDevicePlatform.windows,
  presence: ORPresence.online,
  os: 'windows',
  remote: RemoteDevice(
    id: _peerId,
    name: 'Office',
    platform: 'windows',
    online: true,
    busy: false,
    accepts: true,
  ),
);

List<NetworkInterfaceInfo> _interfaces() => const [
  NetworkInterfaceInfo(name: 'Ethernet', address: '192.168.1.10', kind: NetworkKind.lan),
  NetworkInterfaceInfo(name: 'Tailscale', address: '100.88.1.5', kind: NetworkKind.tailscale),
  NetworkInterfaceInfo(name: 'ZeroTier One', address: '10.147.20.3', kind: NetworkKind.zerotier),
];

Widget _shell(Widget child) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: const [Locale('zh'), Locale('en')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  theme: ORTheme.build(brightness: Brightness.light),
  home: Scaffold(body: child),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('detects all four tiers from local adapters and peer address, direct first', () {
    final ifaces = _interfaces();
    expect(
      availableConnectionModes(
        lanReachable: true,
        relayAvailable: true,
        interfaces: ifaces,
        peerAddress: '192.168.1.20:12345',
      ),
      [ConnectionMode.lan, ConnectionMode.relay],
    );
    expect(
      availableConnectionModes(
        lanReachable: true,
        relayAvailable: true,
        interfaces: ifaces,
        peerAddress: '100.88.1.9:12345',
      ),
      [ConnectionMode.tailscale, ConnectionMode.relay],
    );
    expect(
      availableConnectionModes(
        lanReachable: true,
        relayAvailable: true,
        interfaces: ifaces,
        peerAddress: '10.147.20.9:12345',
      ),
      [ConnectionMode.zerotier, ConnectionMode.relay],
    );
  });

  test('direct priority ordering and relay-only / single-option detection', () {
    expect(
      availableConnectionModes(
        lanReachable: false,
        relayAvailable: true,
        interfaces: _interfaces(),
        peerAddress: '100.88.1.9:12345',
      ),
      [ConnectionMode.relay],
    );
    expect(
      availableConnectionModes(
        lanReachable: true,
        relayAvailable: false,
        interfaces: _interfaces(),
        peerAddress: '100.88.1.9:12345',
      ),
      [ConnectionMode.tailscale],
    );
    expect(
      availableConnectionModes(
        lanReachable: false,
        relayAvailable: false,
        interfaces: _interfaces(),
      ),
      isEmpty,
    );
  });

  test('DERP-relayed Tailscale puts the relay first and keeps Tailscale selectable', () {
    expect(
      availableConnectionModes(
        lanReachable: true,
        relayAvailable: true,
        interfaces: _interfaces(),
        peerAddress: '100.88.1.9:12345',
        tailscaleRelayed: true,
      ),
      [ConnectionMode.relay, ConnectionMode.tailscale],
    );
    expect(
      availableConnectionModes(
        lanReachable: true,
        relayAvailable: false,
        interfaces: _interfaces(),
        peerAddress: '100.88.1.9:12345',
        tailscaleRelayed: true,
      ),
      [ConnectionMode.tailscale],
    );
  });

  test('availableConnectionModesFor consults the relay probe for a tailnet peer', () async {
    final state = await _state();
    state.lan.paired[_peerId]!.address = '100.88.1.9:12345';
    expect(
      await availableConnectionModesFor(
        state,
        _device(),
        interfaces: _interfaces(),
        relayProbe: (_) async => true,
      ),
      [ConnectionMode.relay, ConnectionMode.tailscale],
    );
    expect(
      await availableConnectionModesFor(
        state,
        _device(),
        interfaces: _interfaces(),
        relayProbe: (_) async => false,
      ),
      [ConnectionMode.tailscale, ConnectionMode.relay],
    );
    state.dispose();
  });

  test('degrades to LAN direct + relay when native probing is unavailable', () {
    for (final ifaces in [null, <NetworkInterfaceInfo>[]]) {
      expect(
        availableConnectionModes(
          lanReachable: true,
          relayAvailable: true,
          interfaces: ifaces,
          peerAddress: '10.147.20.9:12345',
        ),
        [ConnectionMode.lan, ConnectionMode.relay],
      );
    }
  });

  test('native interface maps parse only valid coloured kinds', () {
    expect(
      NetworkInterfaceInfo.fromJson({
        'name': 'ZeroTier One',
        'address': '10.147.20.3',
        'kind': 'zerotier',
      }),
      const NetworkInterfaceInfo(name: 'ZeroTier One', address: '10.147.20.3', kind: NetworkKind.zerotier),
    );
    expect(
      NetworkInterfaceInfo.fromJson({'name': 'X', 'address': '10.0.0.1', 'kind': 'other'}),
      isNull,
    );
    expect(NetworkInterfaceInfo.fromJson('not a map'), isNull);
  });

  test('probeNetworkInterfaces returns null on non-Windows platforms', () async {
    expect(await probeNetworkInterfaces(), isNull);
  });

  test('availableConnectionModesFor uses paired address and account session', () async {
    final state = await _state();
    expect(
      await availableConnectionModesFor(state, _device(), interfaces: _interfaces()),
      [ConnectionMode.lan, ConnectionMode.relay],
    );
    state.lan.paired[_peerId]!.address = '10.147.20.9:12345';
    expect(
      await availableConnectionModesFor(state, _device(), interfaces: _interfaces()),
      [ConnectionMode.zerotier, ConnectionMode.relay],
    );
    state.lan.paired[_peerId]!.address = '100.88.1.9:12345';
    expect(
      await availableConnectionModesFor(state, _device(), interfaces: _interfaces()),
      [ConnectionMode.tailscale, ConnectionMode.relay],
    );
    state.dispose();
  });

  test('remoteTargetFor honours forced direct and forced relay', () async {
    final state = await _state();
    final device = _device();
    final direct = remoteTargetFor(state, device, force: ConnectionMode.lan)!;
    expect(direct.isLan, isTrue);
    expect(direct.token, state.lan.paired[_peerId]!.token);
    expect(direct.server, 'http://127.0.0.1:4567');
    expect(direct.relayOnly, isFalse);

    final relay = remoteTargetFor(state, device, force: ConnectionMode.relay)!;
    expect(relay.isLan, isFalse);
    expect(relay.server, 'https://enheng.shenzhuo.vip/');
    expect(relay.token, state.client.session!.token);
    expect(relay.relayOnly, isTrue);
    expect(relay.unlockOwner, 'alice@example.com');
    state.dispose();
  });

  test('remoteTargetFor default remains LAN-first and falls back to relay', () async {
    final state = await _state();
    final device = _device();
    expect(remoteTargetFor(state, device)!.isLan, isTrue);
    state.lan.paired.clear();
    expect(remoteTargetFor(state, device)!.isLan, isFalse);
    state.dispose();
  });

  testWidgets('connection dialog lists available options, highlights fastest direct and cancels', (tester) async {
    final s = S.ofSystem;
    await tester.pumpWidget(_shell(const SizedBox.shrink()));
    final future = ConnectionChoiceDialog.show(
      tester.element(find.byType(SizedBox)),
      const [ConnectionMode.tailscale, ConnectionMode.relay],
    );
    await tester.pumpAndSettle();

    expect(find.text(s.connectionChoiceTitle), findsOneWidget);
    expect(find.text(s.connectionTailscaleDirect), findsOneWidget);
    expect(find.text(s.connectionNasRelay), findsOneWidget);
    expect(find.text(s.connectionDirectHint), findsOneWidget);
    expect(find.text(s.connectionRelayHint), findsOneWidget);
    expect(find.text(s.connectionFastest), findsOneWidget);
    expect(find.textContaining('可手动尝试'), findsNothing);
    expect(find.textContaining('Can try manually'), findsNothing);
    expect(find.byIcon(AppIcons.radioChecked), findsOneWidget);
    expect(find.byIcon(AppIcons.radioUnchecked), findsOneWidget);
    expect(tester.widget<ORListRow>(find.ancestor(
      of: find.text(s.connectionTailscaleDirect),
      matching: find.byType(ORListRow),
    )).trailing, isA<Row>());
    await tester.tap(find.text(s.cancel));
    await tester.pumpAndSettle();
    expect(await future, isNull, reason: 'cancelling the dialog must not start a session');
  });

  testWidgets('connection dialog returns the chosen relay mode', (tester) async {
    final s = S.ofSystem;
    await tester.pumpWidget(_shell(const SizedBox.shrink()));
    final future = ConnectionChoiceDialog.show(
      tester.element(find.byType(SizedBox)),
      const [ConnectionMode.lan, ConnectionMode.tailscale, ConnectionMode.zerotier, ConnectionMode.relay],
    );
    await tester.pumpAndSettle();
    expect(find.text(s.connectionLanDirect), findsOneWidget);
    expect(find.text(s.connectionTailscaleDirect), findsOneWidget);
    expect(find.text(s.connectionZeroTierDirect), findsOneWidget);
    expect(find.text(s.connectionNasRelay), findsOneWidget);
    await tester.tap(find.text(s.connectionNasRelay));
    await tester.pumpAndSettle();
    await tester.tap(find.text(s.connect));
    await tester.pumpAndSettle();
    expect(await future, ConnectionMode.relay);
  });

  testWidgets('chooseConnectionMode returns the single tier directly and reports cancellation', (
    tester,
  ) async {
    final s = S.ofSystem;
    final relayOnly = await _state(lanPaired: false);
    await tester.pumpWidget(
      _shell(AppScope(state: relayOnly, child: const SizedBox.shrink())),
    );
    final single = await chooseConnectionMode(
      tester.element(find.byType(SizedBox)),
      relayOnly,
      _device(),
      interfaces: _interfaces(),
    );
    expect(single.mode, ConnectionMode.relay);
    expect(single.cancelled, isFalse);
    expect(find.text(s.connectionChoiceTitle), findsNothing);
    relayOnly.dispose();

    final both = await _state();
    await tester.pumpWidget(
      _shell(AppScope(state: both, child: const SizedBox.shrink())),
    );
    final future = chooseConnectionMode(
      tester.element(find.byType(SizedBox)),
      both,
      _device(),
      interfaces: _interfaces(),
    );
    await tester.pumpAndSettle();
    expect(find.text(s.connectionChoiceTitle), findsOneWidget);
    await tester.tap(find.text(s.cancel));
    await tester.pumpAndSettle();
    final cancelled = await future;
    expect(cancelled.cancelled, isTrue);
    expect(cancelled.mode, isNull);
    both.dispose();
  });

  testWidgets('native networkInterfaces maps are parsed over the method channel', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('openremote_native');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'networkInterfaces') {
        return [
          {'name': 'Ethernet', 'address': '192.168.1.10', 'kind': 'lan'},
          {'name': 'Tailscale', 'address': '100.88.1.5', 'kind': 'tailscale'},
        ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final interfaces = await probeNetworkInterfaces();
    expect(interfaces, hasLength(2));
    expect(interfaces!.last.kind, NetworkKind.tailscale);
  });
}
