// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/logging/session_data.dart';
import 'package:openremote_app/pages/session/remote_models.dart';

void main() {
  group('LinkHealth.fromEvent', () {
    test('parses a stream-health payload', () {
      final h = LinkHealth.fromEvent({
        'kind': 'stream-health',
        'streamHealth': {
          'captureFps': 7.5,
          'encodeFps': 7.0,
          'sentFps': 6.25,
          'largestSendGapMs': 240.5,
          'encoderTargetBps': 3000000,
          'ceilingBps': 3000000,
          'estimateBps': 1200000,
          'pacerQueueBytes': 4096,
          'qualityBufferedBytes': 512,
          'nackCount': 3,
          'pliCount': 1,
          'keyframeRequests': 2,
          'packetsLost': 0,
        },
      });
      expect(h, isNotNull);
      expect(h!.captureFps, 7.5);
      expect(h.encodeFps, 7.0);
      expect(h.sentFps, 6.25);
      expect(h.largestSendGapMs, 240.5);
      expect(h.encoderTargetBps, 3000000);
      expect(h.ceilingBps, 3000000);
      expect(h.estimateBps, 1200000);
      expect(h.pacerQueueBytes, 4096);
      expect(h.qualityBufferedBytes, 512);
      expect(h.nack, 3);
      expect(h.pli, 1);
      expect(h.keyframeRequests, 2);
      expect(h.packetsLost, 0);
    });

    test('drops corrupt values but keeps the valid ones', () {
      final h = LinkHealth.fromEvent({
        'streamHealth': {
          'captureFps': -1,
          'encodeFps': 'fast',
          'sentFps': 12,
          'encoderTargetBps': double.nan,
          'nackCount': -5,
        },
      });
      expect(h, isNotNull);
      expect(h!.captureFps, isNull);
      expect(h.encodeFps, isNull);
      expect(h.sentFps, 12);
      expect(h.encoderTargetBps, isNull);
      expect(h.nack, isNull);
    });

    test('returns null without a payload or usable rates', () {
      expect(LinkHealth.fromEvent({'kind': 'stream-health'}), isNull);
      expect(LinkHealth.fromEvent({'streamHealth': 'nope'}), isNull);
      expect(
        LinkHealth.fromEvent({
          'streamHealth': {'nackCount': 2},
        }),
        isNull,
      );
    });

    test('copyWith keeps and replaces health', () {
      const first = LinkHealth(captureFps: 30, encodeFps: 30, sentFps: 30);
      const second = LinkHealth(captureFps: 8);
      final stats = const RemoteStats().copyWith(health: first);
      expect(stats.health?.captureFps, 30);
      expect(stats.copyWith(rtt: 120).health?.captureFps, 30);
      expect(stats.copyWith(health: second).health?.captureFps, 8);
    });
  });

  test('ViewerSummary logs link_health every 5 s and keeps it in the summary', () {
    final events = <(String, Map<String, Object>)>[];
    final summary = ViewerSummary(
      (event, fields) => events.add((event, fields)),
      Duration.zero,
    );
    Map<String, Object?> sample(int fps) => {
      'kind': 'stream-health',
      'streamHealth': {
        'captureFps': fps,
        'encodeFps': fps,
        'sentFps': fps,
        'encoderTargetBps': 3000000,
      },
    };
    summary.observe(sample(30), const Duration(seconds: 1));
    summary.observe(sample(8), const Duration(seconds: 3));
    summary.observe({
      'kind': 'frame-stats',
      'captureMs': 3,
      'encodeMs': 42,
      'sendMs': 5,
      'presentFps': 30,
    }, const Duration(seconds: 4));
    summary.observe(sample(7), const Duration(seconds: 6));

    final health = events.where((e) => e.$1 == 'link_health').toList();
    expect(health.length, 2);
    expect(health.first.$2['captureFps'], 30);
    expect(health.last.$2['sentFps'], 7);
    expect(health.last.$2['encodeMs'], 42);
    expect(health.last.$2['captureMs'], 3);

    summary.finish(const Duration(seconds: 7), 'local_close');
    final done = events.firstWhere((e) => e.$1 == 'session_summary').$2;
    expect(done['captureFps'], 7);
    expect(done['encoderTargetBps'], 3000000);
  });
}
