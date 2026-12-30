// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/fnos_gateway.dart';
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

/// In-memory stand-in for %APPDATA%\OpenRemote\fnos-gateway.json so tests
/// never read or write the developer's real cached credentials.
class _FakeGatewayStore {
  _FakeGatewayStore({Map<String, Object?>? entry})
      : entry = entry == null ? null : Map<String, Object?>.from(entry);
  Map<String, Object?>? entry;
  final saved = <Map<String, Object?>>[];

  Future<Map<String, Object?>?> read() async {
    final current = entry;
    return current == null ? null : Map<String, Object?>.from(current);
  }

  Future<bool> save(Map<String, Object?> value) async {
    saved.add(Map<String, Object?>.from(value));
    entry = Map<String, Object?>.from(value);
    return true;
  }
}

_FakeGatewayStore? _gatewayStore;

void _installGatewayHooks({
  _FakeGatewayStore? store,
  Future<FnosGatewayLoginResult> Function({
    required String server,
    required String username,
    required String password,
    String otp,
    bool save,
  })? login,
}) {
  _gatewayStore = store ?? _FakeGatewayStore();
  fnosGatewayTestHooks.status = () => _gatewayStore!.read();
  fnosGatewayTestHooks.login = login;
  fnosGatewayTestHooks.save = (entry) => _gatewayStore!.save(entry);
}

FnosGatewayLoginResult _fnosLoginResult(String password) =>
    FnosGatewayLoginResult(
      true,
      '',
      {
        'origin': 'https://enheng.shenzhuo.vip',
        'server': _gateway,
        'username': 'cached-user',
        'password': password,
        'cookie': 'fnwg_token=valid; ost=valid',
      },
    );

MockClient _fnosSignInClient(List<Uri> requests) => MockClient((request) async {
      requests.add(request.url);
      if (request.url.path.endsWith('/api/accounts/fnos-login')) {
        final expires = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
        return http.Response(
          jsonEncode({
            'user': 'fnos-1000@fnos.local',
            'token': 'a' * 64,
            'expires': expires,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/healthz')) return http.Response('ok', 200);
      return http.Response(
        jsonEncode({'serverVersion': '2.1.3', 'minClientVersion': '1.0.0'}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

Future<AppState> _pumpLogin(
  WidgetTester tester,
  http.Client fake, {
  String server = _gateway,
  _FakeGatewayStore? store,
  Future<FnosGatewayLoginResult> Function({
    required String server,
    required String username,
    required String password,
    String otp,
    bool save,
  })? loginHook,
}) async {
  _installGatewayHooks(store: store, login: loginHook);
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

String _fieldText(WidgetTester tester, String key) => tester
    .widget<EditableText>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(EditableText),
      ),
    )
    .controller
    .text;

String _fnosUsernameText(WidgetTester tester) => _fieldText(tester, 'fnos-username');

String _fnosPasswordText(WidgetTester tester) => _fieldText(tester, 'fnos-password');

ORPressable _loginButton(WidgetTester tester) => tester.widget<ORPressable>(
      find.ancestor(
        of: find.text(S.of(tester.element(find.byType(LoginForm))).login),
        matching: find.byType(ORPressable),
      ),
    );

Finder _rememberRow() => find.byKey(const ValueKey('fnos-remember-password'));

bool _rememberChecked(WidgetTester tester) => tester.widget<Checkbox>(
      find.descendant(
        of: _rememberRow(),
        matching: find.byType(Checkbox),
      ),
    ).value ?? false;

Map<String, Object?> _cachedEntry({String password = ''}) => {
      'origin': 'https://enheng.shenzhuo.vip',
      'server': _gateway,
      'username': 'cached-user',
      if (password.isNotEmpty) 'password': password,
      'cookie': 'fnwg_token=stale',
    };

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
  setUp(() => _installGatewayHooks());
  tearDown(() {
    fnosGatewayTestHooks.status = null;
    fnosGatewayTestHooks.login = null;
    fnosGatewayTestHooks.save = null;
    _gatewayStore = null;
  });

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

  testWidgets('unauthenticated login form prefills cached fnOS username without password', (
    tester,
  ) async {
    // A cached fnos-gateway.json means a previous sign-in, so the account is
    // echoed even while the current OpenRemote session is signed out.
    _installGatewayHooks(
      store: _FakeGatewayStore(entry: {
        'origin': 'https://enheng.shenzhuo.vip',
        'server': _gateway,
        'username': 'cached-user',
        'cookie': 'fnwg_token=stale',
      }),
    );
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
    expect(_fnosUsernameText(tester), 'cached-user');
    expect(_fnosPasswordText(tester), isEmpty);
    expect(_loginButton(tester).onTap, isNull);
    expect(find.textContaining('已缓存'), findsNothing);
  });

  testWidgets('first launch with no cache leaves all gateway fields empty', (tester) async {
    final requests = <Uri>[];
    final g = await _pumpLogin(tester, _routingClient(requests), server: '');
    expect(_serverAddressText(tester), isEmpty);

    await tester.runAsync(() => g.setServer(_gateway, save: false));
    await tester.pumpAndSettle();
    expect(_serverAddressText(tester), _gateway);
    expect(_fnosUsernameText(tester), isEmpty);
    expect(_fnosPasswordText(tester), isEmpty);
    expect(_loginButton(tester).onTap, isNull);
    expect(requests, isEmpty);
  });

  testWidgets('signed-out login form echoes cached server and username but not password', (
    tester,
  ) async {
    final requests = <Uri>[];
    final store = _FakeGatewayStore(entry: {
      'origin': 'https://enheng.shenzhuo.vip',
      'server': _gateway,
      'username': 'cached-user',
      'cookie': 'fnwg_token=stale',
    });
    final g = await _pumpLogin(tester, _routingClient(requests), store: store);
    expect(g.loggedIn, isFalse);
    expect(_serverAddressText(tester), _gateway);
    expect(_fnosUsernameText(tester), 'cached-user');
    expect(_fnosPasswordText(tester), isEmpty);
    expect(_loginButton(tester).onTap, isNull);
  });

  testWidgets('cached credentials for another server are not echoed', (tester) async {
    final requests = <Uri>[];
    final store = _FakeGatewayStore(entry: {
      'origin': 'https://enheng66.fnos.net',
      'server': _gateway2,
      'username': 'other-nas-user',
      'cookie': 'fnwg_token=stale',
    });
    await _pumpLogin(tester, _routingClient(requests), store: store);
    expect(_serverAddressText(tester), _gateway);
    expect(_fnosUsernameText(tester), isEmpty);
    expect(_fnosPasswordText(tester), isEmpty);
    expect(_loginButton(tester).onTap, isNull);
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

  testWidgets('remember password checkbox defaults off and reflects cached password', (
    tester,
  ) async {
    final requests = <Uri>[];
    await _pumpLogin(tester, _routingClient(requests));
    expect(_rememberRow(), findsOneWidget);
    expect(find.text('记住密码'), findsOneWidget);
    expect(_rememberChecked(tester), isFalse);

    // Classic email form has no remember-password checkbox.
    await _pumpLogin(tester, _routingClient(requests), server: _relay);
    expect(_rememberRow(), findsNothing);
    expect(find.text('记住密码'), findsNothing);
  });

  testWidgets('cached password checks the box and refills the password field', (
    tester,
  ) async {
    final requests = <Uri>[];
    final store = _FakeGatewayStore(entry: _cachedEntry(password: 'cached-pass'));
    await _pumpLogin(tester, _routingClient(requests), store: store);
    expect(_fnosUsernameText(tester), 'cached-user');
    expect(_fnosPasswordText(tester), 'cached-pass');
    expect(_rememberChecked(tester), isTrue);
    expect(_loginButton(tester).onTap, isNotNull);
  });

  testWidgets('unchecking remember password erases cached password and prefilled field', (
    tester,
  ) async {
    final requests = <Uri>[];
    final store = _FakeGatewayStore(entry: _cachedEntry(password: 'cached-pass'));
    await _pumpLogin(tester, _routingClient(requests), store: store);
    expect(store.entry!['password'], 'cached-pass');

    await _tapAndFlush(tester, _rememberRow());
    expect(_rememberChecked(tester), isFalse);
    expect(_fnosPasswordText(tester), isEmpty);
    expect(store.entry!['password'], isEmpty);
    expect(store.saved.last['password'], isEmpty);
    expect(_loginButton(tester).onTap, isNull);
  });

  testWidgets('unchecking remember password keeps manually typed password', (
    tester,
  ) async {
    final requests = <Uri>[];
    final store = _FakeGatewayStore(entry: _cachedEntry(password: 'cached-pass'));
    await _pumpLogin(tester, _routingClient(requests), store: store);
    await tester.enterText(find.byKey(const ValueKey('fnos-password')), 'typed-pass');
    await tester.pump();

    await _tapAndFlush(tester, _rememberRow());
    expect(_rememberChecked(tester), isFalse);
    expect(_fnosPasswordText(tester), 'typed-pass');
    expect(store.entry!['password'], isEmpty);
  });

  test('fnosEntryToPersist clears password unless rememberPassword is true', () {
    final entry = {
      'origin': 'https://enheng.shenzhuo.vip',
      'server': _gateway,
      'username': 'cached-user',
      'password': 'typed-pass',
      'cookie': 'fnwg_token=valid',
    };
    expect(
      fnosEntryToPersist(entry, rememberPassword: false)['password'],
      isEmpty,
    );
    expect(
      fnosEntryToPersist(entry, rememberPassword: true)['password'],
      'typed-pass',
    );
    expect(entry['password'], 'typed-pass');
  });

  testWidgets('checked login persists password and refills it on next form', (
    tester,
  ) async {
    final requests = <Uri>[];
    final store = _FakeGatewayStore();
    await _pumpLogin(
      tester,
      _fnosSignInClient(requests),
      store: store,
      loginHook: ({required server, required username, required password, otp = '', save = false}) async =>
          _fnosLoginResult(password),
    );
    await tester.enterText(find.byKey(const ValueKey('fnos-username')), 'cached-user');
    await tester.enterText(find.byKey(const ValueKey('fnos-password')), 'typed-pass');
    await tester.pump();
    await _tapAndFlush(tester, _rememberRow());
    expect(_rememberChecked(tester), isTrue);
    await _tapAndFlush(tester, find.text(S.of(tester.element(find.byType(LoginForm))).login));

    expect(store.saved, hasLength(1));
    expect(store.saved.last['password'], 'typed-pass');
    expect(store.entry!['password'], 'typed-pass');
    expect(
      requests.any((u) => u.path.endsWith('/api/accounts/fnos-login')),
      isTrue,
    );

    // Reopen the login form for the same server: password is refilled and
    // login works without retyping the password.
    await _pumpLogin(
      tester,
      _fnosSignInClient(requests),
      store: store,
      loginHook: ({required server, required username, required password, otp = '', save = false}) async =>
          _fnosLoginResult(password),
    );
    expect(_rememberChecked(tester), isTrue);
    expect(_fnosPasswordText(tester), 'typed-pass');
    await _tapAndFlush(tester, find.text(S.of(tester.element(find.byType(LoginForm))).login));
    expect(store.saved.last['password'], 'typed-pass');
  });

  testWidgets('unchecked login persists no password', (tester) async {
    final requests = <Uri>[];
    final store = _FakeGatewayStore();
    await _pumpLogin(
      tester,
      _fnosSignInClient(requests),
      store: store,
      loginHook: ({required server, required username, required password, otp = '', save = false}) async =>
          _fnosLoginResult(password),
    );
    expect(_rememberChecked(tester), isFalse);
    await tester.enterText(find.byKey(const ValueKey('fnos-username')), 'cached-user');
    await tester.enterText(find.byKey(const ValueKey('fnos-password')), 'typed-pass');
    await tester.pump();
    await _tapAndFlush(tester, find.text(S.of(tester.element(find.byType(LoginForm))).login));
    expect(store.saved, hasLength(1));
    expect(store.saved.last['password'], isEmpty);
    expect(store.entry!['password'], isEmpty);
  });
}
