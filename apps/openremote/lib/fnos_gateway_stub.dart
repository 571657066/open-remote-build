// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OpenRemote contributors. No warranty.

class FnosGatewayStatus {
  const FnosGatewayStatus({this.loggedIn = false, this.username = '', this.server = '', this.origin = ''});
  final bool loggedIn;
  final String username;
  final String server;
  final String origin;
}

class FnosGatewayLoginResult {
  const FnosGatewayLoginResult(this.ok, [this.error = '', this.entry]);
  final bool ok;
  final String error;
  final Map<String, Object?>? entry;
}

Future<FnosGatewayStatus> readFnosGatewayStatus() async => const FnosGatewayStatus();

Future<FnosGatewayLoginResult> loginFnosGateway({
  required String server,
  required String username,
  required String password,
  String otp = '',
  bool save = false,
}) async =>
    const FnosGatewayLoginResult(false, '当前平台不支持本地飞牛登录');

Future<bool> saveFnosGateway(FnosGatewayLoginResult result) async => false;

void clearMemoryFnosGateway() {}

Future<bool> refreshFnosGatewaySilently(Uri uri) async => false;

Future<bool> clearFnosGateway() async => false;
