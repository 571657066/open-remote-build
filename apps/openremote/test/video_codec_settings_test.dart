// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/video_codec_settings.dart';
import 'package:openremote_app/strings.dart';
import 'package:openremote_ui/openremote_ui.dart';

const Map<String, Object?> _probe = {
  'osBuild': 22631,
  'gpuNames': ['Test GPU'],
  'gpuVendor': 'nvidia',
  'driverVersion': '1.2.3',
  'hevcExtensionInstalled': true,
  'encode': {
    'h264': {'supported': true, 'listed': true},
    'h265': {'supported': true, 'listed': false},
    'av1': {'supported': false, 'listed': false},
  },
  'decode': {
    'h264': {
      'supported': true,
      'hardware': true,
      'dxva': true,
      'mftCount': 3,
      'hwMftCount': 1,
    },
    'h265': {
      'supported': true,
      'hardware': false,
      'dxva': false,
      'mftCount': 1,
      'hwMftCount': 0,
    },
    'av1': {
      'supported': false,
      'hardware': false,
      'dxva': false,
      'mftCount': 0,
      'hwMftCount': 0,
    },
  },
};

void main() {
  test('videoCodecProbeSummary shows existing native and display fields', () {
    final s = S.ofSystem;
    final rows = videoCodecProbeSummary(s, _probe, 59.94);
    expect(rows, contains((s.gpuCodecOsBuild, '22631')));
    expect(rows, contains((s.gpuCodecHevcExtension, s.gpuCodecInstalled)));
    expect(rows, contains((s.displayRefreshRate, '59.94 Hz')));
    expect(videoCodecProbeSummary(s, null, 60), [
      (s.displayRefreshRate, '60 Hz'),
    ]);
    expect(videoCodecProbeSummary(s, _probe, null), hasLength(2));
  });

  testWidgets('settings detection panel renders extended capability details', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final s = S.ofSystem;
    var probes = 0;
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('openremote_native');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'videoCodecSupport') {
        probes++;
        return _probe;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.light, accent: ORAccent.blue),
        home: const Material(
          child: SingleChildScrollView(child: VideoCodecSettingsSection()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(probes, 1);
    expect(find.text(s.gpuCodecDetailsTitle), findsOneWidget);
    expect(find.text('${s.gpuCodecOsBuild}：'), findsOneWidget);
    expect(find.text('22631'), findsWidgets);
    expect(find.text('${s.gpuCodecHevcExtension}：'), findsOneWidget);
    expect(find.text(s.gpuCodecInstalled), findsWidgets);
    expect(find.textContaining('${s.displayRefreshRate}：'), findsOneWidget);
    expect(find.text('${s.gpuCodecEncoderListed}：'), findsWidgets);
    expect(find.text('${s.gpuCodecDxva}：'), findsWidgets);
    expect(find.text('${s.gpuCodecMftCount}：'), findsWidgets);
    expect(find.textContaining('可手动尝试'), findsNothing);

    await tester.tap(find.text(s.gpuCodecRecheck));
    await tester.pumpAndSettle();
    expect(probes, 2);
  });
}
