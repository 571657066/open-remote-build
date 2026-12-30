// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OpenRemote contributors. No warranty.

import 'package:flutter/foundation.dart';

/// Overrides for gateway I/O used only by tests. Production never sets these.
/// Kept identical to the IO implementation so both targets share one API.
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
  const FnosGatewayLoginResult(this.ok, [this.error = '', this.entry]);
  final bool ok;
  final String error;
  final Map<String, Object?>? entry;
}

Future<FnosGatewayStatus> readFnosGatewayStatus() async {
  final hook = fnosGatewayTestHooks.status;
  if (hook != null) {
    final m = await hook();
    if (m == null) return const FnosGatewayStatus();
    return FnosGatewayStatus(
      loggedIn: (m['cookie'] as String? ?? '').isNotEmpty,
      username: (m['username'] as String?) ?? '',
      server: (m['server'] as String?) ?? '',
      origin: (m['origin'] as String?) ?? '',
      password: (m['password'] as String?) ?? '',
    );
  }
  return const FnosGatewayStatus();
}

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
  return const FnosGatewayLoginResult(false, '当前平台不支持本地飞牛登录');
}

Map<String, Object?> fnosEntryToPersist(
  Map<String, Object?> entry, {
  required bool rememberPassword,
}) {
  final out = Map<String, Object?>.from(entry);
  if (!rememberPassword) out['password'] = '';
  return out;
}

Future<bool> saveFnosGateway(
  FnosGatewayLoginResult result, {
  required bool rememberPassword,
}) async {
  final entry = result.entry;
  if (!result.ok || entry == null || (entry['cookie'] as String? ?? '').isEmpty) {
    return false;
  }
  final hook = fnosGatewayTestHooks.save;
  if (hook != null) {
    return await hook(
      fnosEntryToPersist(entry, rememberPassword: rememberPassword),
    );
  }
  return false;
}

Future<bool> forgetFnosGatewayPassword() async {
  try {
    final hook = fnosGatewayTestHooks.status;
    final raw = hook != null ? await hook() : null;
    if (raw == null || (raw['password'] as String? ?? '').isEmpty) return false;
    if ((raw['cookie'] as String? ?? '').isEmpty) return false;
    final save = fnosGatewayTestHooks.save;
    if (save == null) return false;
    return await save(fnosEntryToPersist(raw, rememberPassword: false));
  } catch (_) {
    return false;
  }
}

void clearMemoryFnosGateway() {}

Future<bool> refreshFnosGatewaySilently(Uri uri) async => false;

Future<bool> clearFnosGateway() async => false;
