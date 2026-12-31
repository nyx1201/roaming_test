// iOS가 보낸 상태가 이벤트로 기록되는지 확인한다.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_roaming_monitor/core.dart';
import 'package:wifi_roaming_monitor/monitor.dart';
import 'package:wifi_roaming_monitor/store.dart';

const ap1 = 'aa:00:00:00:00:01', ap2 = 'bb:00:00:00:00:01';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late Directory dir;
  late Monitor monitor;
  late MockStreamHandlerEventSink sink;

  setUp(() async {
    messenger.setMockMethodCallHandler(const MethodChannel('wifi_roaming'), (_) async => null);
    messenger.setMockStreamHandler(
      const EventChannel('wifi_roaming/events'),
      MockStreamHandler.inline(onListen: (_, events) {
        sink = events;
      }),
    );
    dir = Directory.systemTemp.createTempSync();
    monitor = Monitor(
      LogStore(File('${dir.path}/events.jsonl')),
      Settings(File('${dir.path}/settings.json')),
      'test',
    );
    await monitor.start();
    await pumpEventQueue();
  });

  tearDown(() async {
    monitor.dispose();
    await pumpEventQueue();
    dir.deleteSync(recursive: true);
  });

  Future<void> link(int t, {bool wifi = true, String? bssid}) async {
    sink.success({
      'type': 'link',
      'wifi': wifi,
      'wall': t,
      'elapsed': t,
      if (bssid != null) ...{'ssid': 'demo', 'bssid': bssid},
    });
    await pumpEventQueue();
  }

  List<(EventType, int, int)> events() => [
    for (final r in monitor.log.records.skip(1)) (r.type, r.time, r.gapMs),
  ];

  test('SSID를 읽지 못해도 끊김과 재연결을 기록한다', () async {
    await link(1000);
    await link(3750);
    expect(events(), isEmpty);
    await link(4000);
    expect(events(), [(EventType.connected, 1000, -1)]);
    expect(monitor.noInfo, isTrue);

    await link(6000, wifi: false);
    expect(monitor.current, isNull);
    expect(popupText(monitor.popup!).$2, contains('읽을 수 없음'));
    await link(7200);
    await link(7450);
    expect(events().skip(1), [
      (EventType.disconnected, 6000, -1),
      (EventType.reconnected, 7200, 1200),
    ]);
  });

  test('읽을 수 있는지 알기 전에 끊겨도 기록한다', () async {
    await link(1000);
    await link(2000, wifi: false);
    expect(events(), [(EventType.connected, 1000, -1), (EventType.disconnected, 2000, -1)]);
  });

  test('연결 직후 잠시 못 읽은 것은 기록하지 않는다', () async {
    await link(1000);
    await link(1250, bssid: ap1);
    expect(events(), [(EventType.connected, 1250, -1)]);
  });

  test('SSID를 읽던 중에는 못 읽는 동안을 연결로 기록하지 않는다', () async {
    await link(1000, bssid: ap1);
    await link(2000, wifi: false);
    await link(3000);
    await link(7000);
    expect(events().length, 2);
    await link(7250, bssid: ap2);
    expect(events().last, (EventType.reconnected, 7250, 5250));
    expect(monitor.log.records.last.verdict, Verdict.unknown);
  });
}
