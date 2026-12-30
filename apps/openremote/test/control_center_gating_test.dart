// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/session/control_center.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/strings.dart';
import 'package:openremote_ui/openremote_ui.dart';

List<ORMenuItem> _items(List<ORMenuEntry> entries) => [
  for (final entry in entries) ...[
    if (entry is ORMenuItem) entry,
    if (entry is ORMenuItem && entry.children != null) ..._items(entry.children!),
  ],
];

ORMenuItem _item(List<ORMenuEntry> entries, String label) =>
    _items(entries).singleWhere((item) => item.label == label);

RemoteStats _stats({
  List<Map<String, Object?>> codecs = const [
    {'codec': 'h265', 'hardware': true},
    {'codec': 'h264', 'hardware': true},
  ],
  List<int> refreshRates = const [60000],
  int maxBitrate = defaultSessionBitrate,
}) =>
    RemoteStats(
      formatReady: true,
      extendedSizes: true,
      maxBitrate: maxBitrate,
      native: const Size(2560, 1440),
      modes: [
        RemoteDisplayMode('1', 2560, 1440, 2560, 1440, refreshRates),
      ],
    ).applyCodecEvent({
      'codec': 'h265',
      'codecPreference': 'auto',
      'codecs': codecs,
    });

List<ORMenuEntry> _menu(
  RemoteStats stats, {
  List<String>? codecsSent,
  List<int?>? fpsSent,
}) =>
    RemoteQualityMenu(
      stats: stats,
      onResolution: (_) {},
      onCodec: (codec) => codecsSent?.add(codec),
      onBitrate: (_) {},
      onFrameRate: (fps) => fpsSent?.add(fps),
    ).entries(S.ofSystem);

void main() {
  test('unsupported codec, true colour and HDR are disabled with no hint text', () {
    final s = S.ofSystem;
    final entries = _menu(_stats());
    final av1 = _item(entries, videoEncoderLabel('av1', s));
    final trueColor = _item(entries, '${s.trueColor} 4:4:4');
    final hdr = _item(entries, 'HDR');

    for (final item in [av1, trueColor, hdr]) {
      expect(item.enabled, isFalse, reason: item.label);
      expect(item.detail, isNull, reason: item.label);
      expect(item.onTap, isNull, reason: item.label);
    }
    for (final item in _items(entries)) {
      if (!item.enabled) expect(item.detail, isNull, reason: item.label);
      expect(item.detail, isNot(contains('可手动尝试')));
      expect(item.detail, isNot(contains('Can try manually')));
      expect(item.detail, isNot(contains('需被控端硬件支持')));
    }
  });

  test('supported true colour and HDR stay enabled and tappable', () {
    final s = S.ofSystem;
    final sent = <String>[];
    final stats = _stats(codecs: const [
      {'codec': 'h265', 'hardware': true},
      {'codec': 'h264', 'hardware': true},
      {'codec': 'h265-444', 'hardware': true},
      {'codec': 'h265-hdr', 'hardware': true},
    ]);
    final entries = _menu(stats, codecsSent: sent);

    final trueColor = _item(entries, '${s.trueColor} 4:4:4');
    expect(trueColor.enabled, isTrue);
    trueColor.onTap?.call();
    expect(sent, ['h265-444']);

    final hdr = _item(entries, 'HDR');
    expect(hdr.enabled, isTrue);
    hdr.onTap?.call();
    expect(sent, ['h265-444', 'h265-hdr']);
  });

  test('maxRefreshRate and frameRateChoices follow the remote display', () {
    expect(const RemoteStats().maxRefreshRate, isNull);
    expect(
      _stats(refreshRates: [59940, 60000]).maxRefreshRate,
      60.0,
    );
    expect(
      _stats(refreshRates: [60000, 120000]).maxRefreshRate,
      120.0,
    );
    expect(frameRateChoices(null), [15, 30, 45, 60, 90]);
    expect(frameRateChoices(30), [15, 30]);
    expect(frameRateChoices(59.94), [15, 30, 45, 60]);
    expect(frameRateChoices(60), [15, 30, 45, 60]);
    expect(frameRateChoices(120), [15, 30, 45, 60, 90]);
  });

  test('frame-rate menu is capped by the remote refresh rate', () {
    final s = S.ofSystem;
    for (final (rates, expected) in [
      (const <int>[30000], [15, 30]),
      (const <int>[59940], [15, 30, 45, 60]),
      (const <int>[60000], [15, 30, 45, 60]),
      (const <int>[120000], [15, 30, 45, 60, 90]),
      (const <int>[], [15, 30, 45, 60, 90]),
    ]) {
      final entries = _menu(_stats(refreshRates: rates));
      final submenu = _item(entries, s.frameRate).children!;
      expect(
        submenu.whereType<ORMenuItem>().skip(1).map((i) => i.label).toList(),
        expected.map((fps) => s.fps(fps)).toList(),
        reason: 'refreshRates=$rates',
      );
    }
  });

  test('bitrate and resolution gating still follow maxBitrate and extendedSizes', () {
    final s = S.ofSystem;
    final entries = _menu(_stats(maxBitrate: 5000000));
    final bitrates = _item(entries, s.bitrate).children!
        .whereType<ORMenuItem>()
        .map((item) => item.label)
        .toList();
    expect(bitrates, contains(s.automaticBitrate(automaticBitrateLimit(5000000))));
    expect(bitrates, contains(s.bitratePreset(5)));
    expect(bitrates, isNot(contains(s.bitratePreset(8))));
    expect(bitrates, isNot(contains(s.bitratePreset(30))));

    final resolutions = _item(entries, s.streamResolution).children!
        .whereType<ORMenuItem>()
        .map((item) => item.label)
        .toList();
    expect(resolutions, contains('2560 × 1440'));
    expect(resolutions, isNot(contains('3840 × 2160')));
  });

  testWidgets('disabled capability rows cannot be tapped in the control centre', (
    tester,
  ) async {
    final s = S.ofSystem;
    final sent = <String>[];
    final stats = _stats();
    final entries = [
      ORMenuItem(label: s.quality, children: _menu(stats, codecsSent: sent)),
    ];
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.light, accent: ORAccent.blue),
        home: Material(
          child: ORCascadingMenu(
            entries: entries,
            width: 260,
            submenuWidth: 420,
            anchorX: 0,
            maxHeight: 900,
            initialOpen: 0,
          ),
        ),
      ),
    );
    expect(find.text('HDR'), findsWidgets);
    expect(find.text('${s.trueColor} 4:4:4'), findsNothing);

    await tester.tap(find.text(s.colorMode).first);
    await tester.pump();
    expect(find.text('${s.trueColor} 4:4:4'), findsOneWidget);
    await tester.tap(find.text('${s.trueColor} 4:4:4'));
    await tester.pump();
    expect(sent, isEmpty);

    await tester.tap(find.text('HDR').first);
    await tester.pump();
    expect(sent, isEmpty);
    expect(find.textContaining('可手动尝试'), findsNothing);
  });
}
