// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OpenRemote contributors. No warranty.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:openremote_client/openremote_client.dart' as client;
import 'package:openremote_native/openremote_native.dart';

/// Overrides for gateway I/O used only by tests. Production never sets these.
/// The stub build exposes the identical API so widget tests run on all targets.
@visibleForTesting
class FnosGatewayTestHooks {
  /// Reads the cached entry as a raw JSON map, or null when there is no cache.
  Future<Map<String, Object?>?> Function()? status;
  Future<FnosGatewayLoginResult> Function({
    required String server,
    required String username,
    required String password,
    String otp,
    bool save,
  })? login;
  Future<bool> Function(Map<String, Object?> entry)? save;
}

@visibleForTesting
final fnosGatewayTestHooks = FnosGatewayTestHooks();

class FnosGatewayStatus {
  const FnosGatewayStatus({
    this.loggedIn = false,
    this.username = '',
    this.server = '',
    this.origin = '',
    this.password = '',
  });
  final bool loggedIn;
  final String username;
  final String server;
  final String origin;
  final String password;
}

class FnosGatewayLoginResult {
  const FnosGatewayLoginResult(
    this.ok, [
    this.error = '',
    this.entry,
  ]);
  final bool ok;
  final String error;

  /// In-memory authenticated entry (cookie/credentials) not yet persisted.
  /// Only saved to disk after the OpenRemote sign-in succeeds.
  final Map<String, Object?>? entry;
}

String _filePath() {
  final env = Platform.environment['OPENREMOTE_GATEWAY_FILE'];
  if (env != null && env.trim().isNotEmpty) return env.trim();
  final m = Platform.environment;
  final String? base;
  if (Platform.isMacOS) {
    base = m['HOME'] == null ? null : '${m['HOME']}/Library/Application Support';
  } else if (Platform.isWindows) {
    base = m['APPDATA'];
  } else {
    base = m['XDG_CONFIG_HOME'] ?? (m['HOME'] == null ? null : '${m['HOME']}/.config');
  }
  if (base == null || base.isEmpty) return '';
  return '$base${Platform.pathSeparator}OpenRemote${Platform.pathSeparator}fnos-gateway.json';
}

Future<Map<String, Object?>?> _readRawEntry() async {
  final hook = fnosGatewayTestHooks.status;
  if (hook != null) return await hook();
  try {
    final p = _filePath();
    if (p.isEmpty) return null;
    final f = File(p);
    if (!f.existsSync()) return null;
    final m = jsonDecode(await f.readAsString());
    if (m is! Map) return null;
    return m.cast<String, Object?>();
  } catch (_) {
    return null;
  }
}

Future<FnosGatewayStatus> readFnosGatewayStatus() async {
  final m = await _readRawEntry();
  if (m == null) return const FnosGatewayStatus();
  final cookie = (m['cookie'] as String?) ?? '';
  return FnosGatewayStatus(
    loggedIn: cookie.isNotEmpty,
    username: (m['username'] as String?) ?? '',
    server: (m['server'] as String?) ?? '',
    origin: (m['origin'] as String?) ?? '',
    password: (m['password'] as String?) ?? '',
  );
}

/// Authenticates against the fnOS gateway without caching to disk by default.
/// On success the returned [FnosGatewayLoginResult.entry] is installed as the
/// in-memory gateway credential; call [saveFnosGateway] only after the
/// OpenRemote sign-in succeeds.
Future<FnosGatewayLoginResult> loginFnosGateway({
  required String server,
  required String username,
  required String password,
  String otp = '',
  bool save = false,
}) async {
  final hook = fnosGatewayTestHooks.login;
  if (hook != null) {
    return await hook(
      server: server,
      username: username,
      password: password,
      otp: otp,
      save: save,
    );
  }
  final helper = await OpenRemoteNative.helperInfo();
  if (helper == null) {
    return const FnosGatewayLoginResult(false, '未找到本目录下的 open-remote.exe 组件，请完整解压客户端包');
  }
  Process? process;
  try {
    process = await Process.start(
      helper.path,
      ['fnos-auth', 'login', if (!save) '-no-save'],
      environment: helper.environment,
    );
    final stdoutFuture = process.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
    final stderrFuture = process.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
    process.stdin.writeln(jsonEncode({
      'server': server,
      'username': username,
      'password': password,
      'otp': otp,
    }));
    await process.stdin.close();
    final code = await process.exitCode.timeout(const Duration(seconds: 55));
    final out = (await stdoutFuture).trim();
    await stderrFuture;

    Map<String, Object?>? lastJson;
    for (final line in out.split('\n').reversed) {
      final t = line.trim();
      if (t.startsWith('{') && t.endsWith('}')) {
        try {
          final decoded = jsonDecode(t);
          if (decoded is Map) {
            lastJson = decoded.cast<String, Object?>();
            break;
          }
        } catch (_) {}
      }
    }
    if (code == 0 && lastJson != null && lastJson['ok'] == true) {
      final entry = {
        'origin': lastJson['origin'] ?? '',
        'server': lastJson['server'] ?? '',
        'username': lastJson['username'] ?? '',
        'password': lastJson['password'] ?? '',
        'cookie': lastJson['cookie'] ?? '',
      };
      if (!save) {
        client.setMemoryGatewayEntry(entry);
      } else {
        client.setMemoryGatewayEntry(null);
      }
      return FnosGatewayLoginResult(true, '', entry);
    }
    final errMsg = (lastJson?['error'] as String?) ?? '';
    if (errMsg.isNotEmpty) return FnosGatewayLoginResult(false, errMsg);
    return FnosGatewayLoginResult(false, '飞牛登录组件异常退出（退出码 $code）');
  } on TimeoutException {
    process?.kill();
    return const FnosGatewayLoginResult(false, '登录飞牛超时，请检查当前网络能否访问飞牛地址');
  } catch (e) {
    process?.kill();
    return FnosGatewayLoginResult(false, '调用飞牛登录组件失败：$e');
  }
}

Future<bool>? _silentRefreshInFlight;
DateTime _lastSilentRefreshAt = DateTime.fromMillisecondsSinceEpoch(0);

/// Re-authenticates to fnOS using the credentials already cached in
/// fnos-gateway.json, coalescing concurrent callers so only one helper process
/// runs at a time. Returns true when a fresh cookie has been saved.
Future<bool> refreshFnosGatewaySilently(Uri uri) async {
  final running = _silentRefreshInFlight;
  if (running != null) return running;
  if (DateTime.now().difference(_lastSilentRefreshAt).inSeconds < 15) {
    return true;
  }
  final completer = Completer<bool>();
  _silentRefreshInFlight = completer.future;
  try {
    final p = _filePath();
    if (p.isEmpty) {
      completer.complete(false);
      return await completer.future;
    }
    final raw = jsonDecode(await File(p).readAsString());
    if (raw is! Map) {
      completer.complete(false);
      return await completer.future;
    }
    final server = (raw['server'] as String?) ?? '';
    final username = (raw['username'] as String?) ?? '';
    final password = (raw['password'] as String?) ?? '';
    final su = Uri.tryParse(server);
    if (su == null || username.isEmpty || password.isEmpty) {
      completer.complete(false);
      return await completer.future;
    }
    final sameHost = su.scheme == uri.scheme &&
        su.host.toLowerCase() == uri.host.toLowerCase() &&
        (su.port == uri.port || (su.hasPort == false && uri.hasPort == false));
    final basePath = su.path.replaceAll(RegExp(r'/$'), '');
    final pathOk = basePath.isEmpty ||
        uri.path == basePath ||
        uri.path.startsWith('$basePath/');
    if (!sameHost || !pathOk) {
      completer.complete(false);
      return await completer.future;
    }
    final result = await loginFnosGateway(
      server: server,
      username: username,
      password: password,
      save: true,
    );
    if (result.ok) {
      _lastSilentRefreshAt = DateTime.now();
    }
    completer.complete(result.ok);
  } catch (_) {
    if (!completer.isCompleted) completer.complete(false);
  } finally {
    _silentRefreshInFlight = null;
  }
  return completer.future;
}

Future<bool> _persistEntry(Map<String, Object?> entry) async {
  final hook = fnosGatewayTestHooks.save;
  if (hook != null) return await hook(Map<String, Object?>.from(entry));
  final helper = await OpenRemoteNative.helperInfo();
  if (helper == null) return false;
  Process? process;
  try {
    process = await Process.start(
      helper.path,
      const ['fnos-auth', 'save'],
      environment: helper.environment,
    );
    process.stdin.writeln(jsonEncode(entry));
    await process.stdin.close();
    final code = await process.exitCode.timeout(const Duration(seconds: 20));
    return code == 0;
  } on TimeoutException {
    process?.kill();
    return false;
  } catch (_) {
    process?.kill();
    return false;
  }
}

/// Pure persistence policy: an empty password is omitted by
/// `fnosgw.Entry.Password` (omitempty), so clearing it removes the plaintext
/// password from fnos-gateway.json while keeping the rest of the entry intact.
Map<String, Object?> fnosEntryToPersist(
  Map<String, Object?> entry, {
  required bool rememberPassword,
}) {
  final out = Map<String, Object?>.from(entry);
  if (!rememberPassword) out['password'] = '';
  return out;
}

/// Persists the authenticated entry to disk. Call only after the OpenRemote
/// sign-in succeeds so a failed attempt never caches fnOS credentials.
Future<bool> saveFnosGateway(
  FnosGatewayLoginResult result, {
  required bool rememberPassword,
}) async {
  final entry = result.entry;
  if (!result.ok || entry == null || (entry['cookie'] as String? ?? '').isEmpty) {
    return false;
  }
  final saved = await _persistEntry(
    fnosEntryToPersist(entry, rememberPassword: rememberPassword),
  );
  if (saved) client.setMemoryGatewayEntry(null);
  return saved;
}

/// Immediately removes a cached plaintext password while keeping the cached
/// cookie and account. Returns false when there is no cache, no password or no
/// helper available; never throws.
Future<bool> forgetFnosGatewayPassword() async {
  try {
    final raw = await _readRawEntry();
    if (raw == null || (raw['password'] as String? ?? '').isEmpty) return false;
    if ((raw['cookie'] as String? ?? '').isEmpty) return false;
    return await _persistEntry(
      fnosEntryToPersist(raw, rememberPassword: false),
    );
  } catch (_) {
    return false;
  }
}

/// Drops any in-memory gateway credential (e.g. after a failed sign-in).
void clearMemoryFnosGateway() => client.setMemoryGatewayEntry(null);

Future<bool> clearFnosGateway() async {
  clearMemoryFnosGateway();
  try {
    final p = _filePath();
    if (p.isEmpty) return false;
    final f = File(p);
    if (await f.exists()) await f.delete();
    return true;
  } catch (_) {
    return false;
  }
}
