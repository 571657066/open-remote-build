// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/main.dart';
import 'package:openremote_app/pages/login.dart';
import 'package:openremote_app/state.dart';
import 'package:openremote_app/strings.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _gateway = 'https://enheng.shenzhuo.vip/app/openremote';
const _gateway2 = 'https://enheng66.fnos.net/app/openremote';
const _relay = 'https://relay.example.com';
const _relay2 = 'https://relay2.example.com';

MockClient _routingClient(
  List<Uri> requests, {
  Future<http.Response> Function(Uri url)? healthz,
}) {
  return MockClient((request) async {
    requests.add(request.url);
    if (request.url.path.endsWith('/healthz')) {
      return healthz == null
          ? http.Response('ok', 200)
          : await healthz(request.url);
    }
    return http.Response(
      jsonEncode({'serverVersion': '2.1.3', 'minClientVersion': '1.0.0'}),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
}

Future<AppState> _pumpLogin(
  WidgetTester tester,
  http.Client fake, {
  String server = _gateway,
}) async {
  SharedPreferences.setMockInitialValues({});
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(OpenRemoteApp(
    key: UniqueKey(),
    client: OpenRemoteClient(httpClient: fake),
  ));
  await tester.pumpAndSettle();
  final rootContext = tester.element(find.byType(Navigator).first);
  final g = AppScope.of(rootContext);
  await tester.runAsync(() => g.setServer(server, save: false));
  await tester.pumpAndSettle();

  Navigator.of(rootContext).push(
    MaterialPageRoute<void>(builder: (_) => const LoginPage()),
  );
  await tester.pumpAndSettle();
  return g;
}

Finder _serverAddressField() => find.byKey(const ValueKey('server-address'));

String _serverAddressText(WidgetTester tester) => tester
    .widget<EditableText>(find.descendant(
      of: _serverAddressField(),
      matching: find.byType(EditableText),
    ))
    .controller
    .text;

Future<void> _setServerAddress(WidgetTester tester, String value) async {
  await tester.enterText(_serverAddressField(), value);
  await tester.pumpAndSettle();
}

/// Flushes async work triggered by a tap, then settles animations. Login
/// buttons show a repeating ORLoading spinner while busy, so pumpAndSettle
/// must not be called until the async work has completed.
Future<void> _tapAndFlush(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  await tester.pump();
  await tester.pumpAndSettle();
}

void main() {
  test('isFnosGatewayServerAddress matches only /app/ paths', () {
    expect(isFnosGatewayServerAddress('https://enheng.shenzhuo.vip/app/openremote'), isTrue);
    expect(isFnosGatewayServerAddress('https://enheng66.fnos.net/app/openremote/'), isTrue);
    expect(isFnosGatewayServerAddress('https://relay.example.com'), isFalse);
    expect(isFnosGatewayServerAddress('http://192.168.1.10:18080'), isFalse);
    expect(isFnosGatewayServerAddress(''), isFalse);
    expect(isFnosGatewayServerAddress(null), isFalse);
  });

  testWidgets('gateway mode shows fnOS login only (no register)', (tester) async {
    final requests = <Uri>[];
    final fake = _routingClient(requests);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(OpenRemoteApp(client: OpenRemoteClient(httpClient: fake)));
    await tester.pumpAndSettle();
    final rootContext = tester.element(find.byType(Navigator).first);
    final g = AppScope.of(rootContext);
    await tester.runAsync(
      () => g.setServer('https://enheng.shenzhuo.vip/app/openremote', save: false),
    );
    await tester.pumpAndSettle();

    Navigator.of(rootContext).push(
      MaterialPageRoute<void>(builder: (_) => const LoginPage()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('fnos-username')), findsOneWidget);
    expect(find.byKey(const ValueKey('fnos-password')), findsOneWidget);
    final s = S.of(tester.element(find.byType(LoginForm)));
    expect(find.text(s.goRegister), findsNothing);
    expect(find.text(s.noAccount), findsNothing);
    expect(find.text(s.forgot), findsNothing);

    // Non-gateway address keeps classic email login.
    await tester.runAsync(() => g.setServer('https://relay.example.com', save: false));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fnos-username')), findsNothing);
    expect(find.text(s.goRegister), findsOneWidget);
  });

  // Strategy 1: gateway form has prefilled server-address field and no prompt.
  testWidgets('gateway form shows prefilled server address and hides NAS prompt', (tester) async {
    final requests = <Uri>[];
    final g = await _pumpLogin(tester, _routingClient(requests));
    expect(_serverAddressField(), findsOneWidget);
    expect(_serverAddressText(tester), g.server);
    expect(find.text('使用飞牛 NAS 账号直接登录，无需注册'), findsNothing);
  });

  // Strategy 2: classic form also has the prefilled server-address field.
  testWidgets('classic form shows prefilled server address', (tester) async {
    final requests = <Uri>[];
    final g = await _pumpLogin(tester, _routingClient(requests), server: _relay);
    expect(_serverAddressField(), findsOneWidget);
    expect(_serverAddressText(tester), g.server);
    expect(find.byKey(const ValueKey('fnos-username')), findsNothing);
  });

  // Strategy 3 (gateway): empty address blocks login without any request.
  testWidgets('empty server address blocks gateway login', (tester) async {
    final requests = <Uri>[];
    await _pumpLogin(tester, _routingClient(requests));
    final s = S.of(tester.element(find.byType(LoginForm)));
    await tester.enterText(find.byKey(const ValueKey('fnos-password')), 'fnos-pass');
    await tester.pump();
    await _setServerAddress(tester, '');
    await _tapAndFlush(tester, find.text(s.login));
    expect(find.text('请先填写服务器地址'), findsOneWidget);
    expect(requests, isEmpty);
  });

  // Strategy 3 (classic): empty address blocks email login without any request.
  testWidgets('empty server address blocks classic login', (tester) async {
    final requests = <Uri>[];
    await _pumpLogin(tester, _routingClient(requests), server: _relay);
    final s = S.of(tester.element(find.byType(LoginForm)));
    await _setServerAddress(tester, '');
    await tester.enterText(find.byType(TextField).at(1), 'alice@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'secret1');
    await tester.pump();
    await _tapAndFlush(tester, find.text(s.login));
    expect(find.text('请先填写服务器地址'), findsOneWidget);
    expect(requests, isEmpty);
  });

  // Strategy 4a: changed gateway address is applied before fnOS login.
  testWidgets('gateway login applies edited address before submitting', (tester) async {
    final requests = <Uri>[];
    final g = await _pumpLogin(tester, _routingClient(requests));
    final s = S.of(tester.element(find.byType(LoginForm)));
    await _setServerAddress(tester, _gateway2);
    await tester.enterText(find.byKey(const ValueKey('fnos-username')), 'fnos-user');
    await tester.enterText(find.byKey(const ValueKey('fnos-password')), 'fnos-pass');
    await tester.pump();
    await _tapAndFlush(tester, find.text(s.login));
    expect(g.server, _gateway2);
    // The fnOS helper is unavailable in widget tests; reaching its error proves
    // loginFnosGateway was called after setServer.
    expect(find.textContaining('未找到本目录下的 open-remote.exe 组件'), findsOneWidget);
    expect(requests.where((u) => u.host == 'enheng.shenzhuo.vip'), isEmpty);
  });

  // Strategy 4b: changed address with an empty password cannot submit a
  // gateway login (no cookie direct login / no request).
  testWidgets('changing address with empty password sends no gateway login', (tester) async {
    final requests = <Uri>[];
    await _pumpLogin(tester, _routingClient(requests));
    final s = S.of(tester.element(find.byType(LoginForm)));
    await _setServerAddress(tester, _gateway2);
    final loginButton = tester.widget<ORPressable>(find.ancestor(
      of: find.text(s.login),
      matching: find.byType(ORPressable),
    ));
    expect(loginButton.onTap, isNull);
    await _tapAndFlush(tester, find.text(s.login));
    expect(requests, isEmpty);
  });

  // Strategy 5: changed classic address is applied before email login.
  testWidgets('classic login applies edited address before submitting', (tester) async {
    final requests = <Uri>[];
    final g = await _pumpLogin(tester, _routingClient(requests), server: _relay);
    final s = S.of(tester.element(find.byType(LoginForm)));
    await _setServerAddress(tester, _relay2);
    await tester.enterText(find.byType(TextField).at(1), 'alice@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'secret1');
    await tester.pump();
    await _tapAndFlush(tester, find.text(s.login));
    expect(g.server, _relay2);
    expect(
      requests.any((u) => u.host == 'relay2.example.com' && u.path.endsWith('/api/accounts/login')),
      isTrue,
    );
    expect(requests.where((u) => u.host == 'relay.example.com'), isEmpty);
  });

  // Strategy 6: cross-mode address change only switches forms, never logs in.
  testWidgets('gateway to relay address only switches to classic form', (tester) async {
    final requests = <Uri>[];
    final g = await _pumpLogin(tester, _routingClient(requests));
    final s = S.of(tester.element(find.byType(LoginForm)));
    await _setServerAddress(tester, _relay);
    await tester.enterText(find.byKey(const ValueKey('fnos-username')), 'fnos-user');
    await tester.enterText(find.byKey(const ValueKey('fnos-password')), 'fnos-pass');
    await tester.pump();
    await _tapAndFlush(tester, find.text(s.login));
    expect(g.server, _relay);
    expect(find.byKey(const ValueKey('fnos-username')), findsNothing);
    expect(find.text(s.goRegister), findsOneWidget);
    expect(requests, isEmpty);
  });

  testWidgets('relay to gateway address only switches to fnOS form', (tester) async {
    final requests = <Uri>[];
    final g = await _pumpLogin(tester, _routingClient(requests), server: _relay);
    final s = S.of(tester.element(find.byType(LoginForm)));
    await _setServerAddress(tester, _gateway);
    await tester.enterText(find.byType(TextField).at(1), 'alice@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'secret1');
    await tester.pump();
    await _tapAndFlush(tester, find.text(s.login));
    expect(g.server, _gateway);
    expect(find.byKey(const ValueKey('fnos-username')), findsOneWidget);
    expect(requests, isEmpty);
  });

  // Strategy 7: check button success, failure, independence and empty disable.
  testWidgets('check button reports reachable and unreachable servers', (tester) async {
    final failures = _routingClient(<Uri>[], healthz: (_) async => http.Response('bad', 500));
    await _pumpLogin(tester, failures);
    final s = S.of(tester.element(find.byType(LoginForm)));
    await _tapAndFlush(tester, find.text(s.checkServer));
    expect(find.text(s.loginFailed), findsOneWidget);

    final ok = _routingClient(<Uri>[]);
    await _pumpLogin(tester, ok);
    final s2 = S.of(tester.element(find.byType(LoginForm)));
    await _tapAndFlush(tester, find.text(s2.checkServer));
    expect(find.text(s2.serverReachable), findsOneWidget);
  });

  testWidgets('check button does not block login and disables on empty address', (tester) async {
    final completer = Completer<http.Response>();
    final requests = <Uri>[];
    final fake = _routingClient(
      requests,
      healthz: (_) => completer.future,
    );
    await _pumpLogin(tester, fake);
    final s = S.of(tester.element(find.byType(LoginForm)));
    await tester.enterText(find.byKey(const ValueKey('fnos-password')), 'fnos-pass');
    await tester.pump();
    await tester.tap(find.text(s.checkServer));
    await tester.pump();
    expect(find.text(s.checkingServer), findsOneWidget);

    // Login remains usable while checking (empty username produces its error).
    await tester.tap(find.text(s.login));
    await tester.pump();
    expect(find.text('请输入飞牛账号和密码'), findsOneWidget);

    completer.complete(http.Response('ok', 200));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text(s.serverReachable), findsOneWidget);

    await _setServerAddress(tester, '');
    final button = tester.widget<ORButton>(find.widgetWithText(ORButton, s.checkServer));
    expect(button.onPressed, isNull);
  });

  // Strategy 9: resetAccount form has no server address field.
  testWidgets('resetAccount form hides server address field', (tester) async {
    final requests = <Uri>[];
    await _pumpLogin(tester, _routingClient(requests));
    final rootContext = tester.element(find.byType(Navigator).first);
    Navigator.of(rootContext).push(
      MaterialPageRoute<void>(builder: (_) => const PasswordChangePage(email: 'alice@example.com')),
    );
    await tester.pumpAndSettle();
    expect(_serverAddressField(), findsNothing);
  });

  // Strategy 8: neither login host has a ServerLine change/configure row.
  testWidgets('login page has no ServerLine change/configure text', (tester) async {
    final requests = <Uri>[];
    await _pumpLogin(tester, _routingClient(requests));
    final s = S.of(tester.element(find.byType(LoginForm)));
    expect(find.text(s.changeServer), findsNothing);
    expect(find.text(s.configureServer), findsNothing);
    expect(find.text(s.reconfigureServer), findsNothing);
  });

  testWidgets('login dialog (form and QR) has no ServerLine', (tester) async {
    final requests = <Uri>[];
    final fake = _routingClient(requests);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(OpenRemoteApp(
      key: UniqueKey(),
      client: OpenRemoteClient(httpClient: fake),
    ));
    await tester.pumpAndSettle();
    final rootContext = tester.element(find.byType(Navigator).first);
    final g = AppScope.of(rootContext);
    await tester.runAsync(() => g.setServer(_relay, save: false));
    await tester.pumpAndSettle();

    Navigator.of(rootContext).push(
      MaterialPageRoute<void>(builder: (_) => const LoginDialog()),
    );
    await tester.pumpAndSettle();
    final s = S.of(tester.element(find.byType(LoginForm)));
    expect(find.text(s.changeServer), findsNothing);
    expect(find.text(s.configureServer), findsNothing);
    expect(find.text(s.reconfigureServer), findsNothing);

    // QR branch stays reachable and can switch back to the form to edit address.
    await tester.tap(find.byTooltip(s.qrLogin));
    await tester.pumpAndSettle();
    expect(find.text(s.changeServer), findsNothing);
    expect(find.text(s.configureServer), findsNothing);
    expect(find.text(s.accountPasswordLogin), findsOneWidget);
    await tester.tap(find.text(s.accountPasswordLogin));
    await tester.pumpAndSettle();
    expect(_serverAddressField(), findsOneWidget);
  });

  testWidgets('login dialog has a working top-right close button', (tester) async {
    final requests = <Uri>[];
    final fake = _routingClient(requests);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(OpenRemoteApp(client: OpenRemoteClient(httpClient: fake)));
    await tester.pumpAndSettle();
    final rootContext = tester.element(find.byType(Navigator).first);
    final s = S.of(rootContext);
    await tester.runAsync(
      () => AppScope.of(rootContext).setServer(_gateway, save: false),
    );
    await tester.pumpAndSettle();

    Navigator.of(rootContext).push(
      MaterialPageRoute<void>(builder: (_) => const LoginDialog()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LoginDialog), findsOneWidget);
    expect(find.byTooltip(s.close), findsOneWidget);
    await _tapAndFlush(tester, find.byTooltip(s.close));
    expect(find.byType(LoginDialog), findsNothing);
  });

  testWidgets('unauthenticated login form does not prefill cached fnOS username', (
    tester,
  ) async {
    // Even with a cached fnos-gateway.json on disk, an unauthenticated client
    // must not prefill the fnOS account field.
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final fake = _routingClient(<Uri>[]);
    await tester.pumpWidget(OpenRemoteApp(client: OpenRemoteClient(httpClient: fake)));
    await tester.pumpAndSettle();
    final rootContext = tester.element(find.byType(Navigator).first);
    final g = AppScope.of(rootContext);
    await tester.runAsync(() => g.setServer(_gateway, save: false));
    await tester.pumpAndSettle();

    Navigator.of(rootContext).push(
      MaterialPageRoute<void>(builder: (_) => const LoginDialog()),
    );
    await tester.pumpAndSettle();
    expect(g.loggedIn, isFalse);
    final user = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('fnos-username')),
        matching: find.byType(EditableText),
      ),
    );
    expect(user.controller.text, isEmpty);
    expect(find.textContaining('已缓存'), findsNothing);
  });

  testWidgets('unauthenticated startup does not load the LAN directory', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'lan.pairs.v1': [
        jsonEncode({
          'id': 'b' * 32,
          'name': 'Stale PC',
          'platform': 'windows',
          'pin': 'd' * 64,
        }),
      ],
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final fake = _routingClient(<Uri>[]);
    await tester.pumpWidget(OpenRemoteApp(client: OpenRemoteClient(httpClient: fake)));
    await tester.pumpAndSettle();
    final rootContext = tester.element(find.byType(Navigator).first);
    final g = AppScope.of(rootContext);
    expect(g.loggedIn, isFalse);
    expect(g.lan.paired, isEmpty);
    expect(g.devices, isEmpty);
    expect(find.text('Stale PC'), findsNothing);
  });
}
