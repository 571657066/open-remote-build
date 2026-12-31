// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/pages/session/session_ipc_protocol.dart';

/// `sharedStats` carries the negotiated codec, so it has to take part in
/// `SessionSharedState` equality. Otherwise a `ValueNotifier` keeps the old
/// value for a stats-only update and the control centre stays stuck on the
/// session's initial snapshot while the stream already runs another codec.
void main() {
  const h264 = RemoteStats(codec: 'h264', codecPreference: 'auto');

  test('states differing only in sharedStats are not equal', () {
    final a = SessionSharedState();
    final b = SessionSharedState(sharedStats: h264);
    final c = SessionSharedState(sharedStats: const RemoteStats());

    expect(a == b, isFalse);
    expect(b == a, isFalse);
    // `const RemoteStats()` is canonicalised, so this is the same instance.
    expect(a == c, isTrue);
  });

  test('a stats-only change still notifies a ValueNotifier listener', () {
    final a = SessionSharedState();
    final b = SessionSharedState(sharedStats: h264);
    final notifier = ValueNotifier<SessionSharedState>(a);
    addTearDown(notifier.dispose);
    var notified = 0;
    notifier.addListener(() => notified++);

    notifier.value = b;

    expect(notified, 1);
    expect(notifier.value.sharedStats.codec, 'h264');
  });

  test('equal states share a hashCode', () {
    final a = SessionSharedState();
    final c = SessionSharedState(sharedStats: const RemoteStats());

    expect(a == c, isTrue);
    expect(a.hashCode, c.hashCode);
  });
}
