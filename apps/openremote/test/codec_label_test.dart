// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/strings.dart';

/// `S.ofSystem` reads the platform locale, so pin it to keep the expected
/// labels literal instead of depending on the machine running the tests.
S _useLocale(String languageCode) {
  final dispatcher = TestWidgetsFlutterBinding.instance.platformDispatcher;
  dispatcher.localeTestValue = Locale(languageCode);
  addTearDown(dispatcher.clearLocaleTestValue);
  return S.ofSystem;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('auto preference appends the negotiated codec', () {
    final s = _useLocale('zh');
    expect(s.auto, '自动');
    expect(
      videoCodecShortcut(
        const RemoteStats(codec: 'h265', codecPreference: 'auto'),
        s,
      ),
      '自动 · H.265',
    );
  });

  test('the same shortcut reads the same in English', () {
    final s = _useLocale('en');
    expect(s.auto, 'Auto');
    expect(
      videoCodecShortcut(
        const RemoteStats(codec: 'h265', codecPreference: 'auto'),
        s,
      ),
      'Auto · H.265',
    );
  });

  test('auto preference alone while the codec is still unknown', () {
    final s = _useLocale('zh');
    expect(
      videoCodecShortcut(const RemoteStats(codecPreference: 'auto'), s),
      '自动',
    );
    expect(
      videoCodecShortcut(const RemoteStats(codec: 'auto', codecPreference: 'auto'), s),
      '自动',
    );
  });

  test('a plain codec preference shows that codec, not the active one', () {
    final s = _useLocale('zh');
    expect(
      videoCodecShortcut(
        const RemoteStats(codec: 'h265', codecPreference: 'h264'),
        s,
      ),
      'H.264',
    );
    expect(
      videoCodecShortcut(
        const RemoteStats(codec: 'h265', codecPreference: 'h265'),
        s,
      ),
      'H.265',
    );
  });

  test('a codec with an encoder backend shows the encoder choice', () {
    final s = _useLocale('zh');
    expect(
      videoCodecShortcut(
        const RemoteStats(codec: 'h265', codecPreference: 'h265:amf'),
        s,
      ),
      videoEncoderLabel('h265:amf', s),
    );
  });

  test('a true colour or HDR stream shows the negotiated stream', () {
    final s = _useLocale('zh');
    expect(
      videoCodecShortcut(
        const RemoteStats(codec: 'h265-444', codecPreference: 'auto'),
        s,
      ),
      'H.265 · 4:4:4',
    );
    expect(
      videoCodecShortcut(
        const RemoteStats(codec: 'h265-hdr', codecPreference: 'auto'),
        s,
      ),
      'H.265 · HDR10',
    );
  });

  test('a pending codec negotiation shows a placeholder', () {
    final s = _useLocale('zh');
    expect(
      videoCodecShortcut(
        const RemoteStats(
          codec: 'h265',
          codecPreference: 'auto',
          codecPending: true,
        ),
        s,
      ),
      '…',
    );
  });
}
