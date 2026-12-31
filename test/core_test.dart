// 판정 규칙과 CSV 형식이 안드로이드 앱과 같은지 확인한다.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_roaming_monitor/core.dart';
import 'package:wifi_roaming_monitor/store.dart';

const ap1High = 'aa:00:00:00:00:03', ap1Five = 'aa:00:00:00:00:01', ap1Two = 'aa:00:00:00:00:02';
const ap2Five = 'bb:00:00:00:00:01', noChannel = 'aa:00:00:00:00:04';

final aps = parseAps('''
# 5GHz ch36 (5180MHz), -50dBm
$ap1Five=AP1
# 2.4GHz ch6
$ap1Two=AP1
# 5GHz ch149
$ap1High=AP1
# 5GHz ch36
$ap2Five=AP2
$noChannel=AP1
''');

void main() {
  group('판정', () {
    late List<LogRecord> records;
    late EventDetector detector;

    void sample(String bssid, int t, {String ssid = 'demo'}) => detector.onSample(
      Snapshot(ssid: ssid, bssid: bssid, frequency: aps[bssid]?.frequency ?? 0),
      t,
      t,
    );

    void expectTypes(List<EventType> types) =>
        expect(records.map((r) => r.type), [EventType.connected, ...types]);

    setUp(() {
      records = [];
      detector = EventDetector(
        (type, info, prev, gap, detail, wall) => records.add(
          LogRecord(
            wall,
            type,
            info: info,
            apName: aps[info.bssid]?.name ?? '',
            prev: prev,
            prevApName: aps[prev?.bssid]?.name ?? '',
            gapMs: gap,
            detail: detail,
          ),
        ),
      )..aps = aps;
      sample(ap1Five, 0);
    });

    test('AP 간 로밍은 같은 채널이면 한 건이다', () {
      sample(ap2Five, 1000);
      expectTypes([EventType.apRoaming]);
      expect(records.last.verdict, Verdict.roaming);
    });

    test('같은 AP의 다른 대역은 밴드 스티어링이다', () {
      sample(ap1Two, 1000);
      expectTypes([EventType.bandSteering, EventType.bandChanged]);
      expect(records.last.verdict, isNull);
    });

    test('같은 AP, 같은 대역의 전환', () {
      sample(ap1High, 1000);
      expectTypes([EventType.apInternalSwitch, EventType.channelChanged]);
    });

    test('등록하지 않은 AP와 대역은 추측하지 않는다', () {
      sample(noChannel, 1000);
      sample('cc:00:00:00:00:01', 2000);
      expectTypes([EventType.apInternalSwitch, EventType.bssidChanged]);
      expect(records[1].verdict, Verdict.sameApUnknownBand);
    });

    test('측정 중에 채널을 등록해도 채널 변경으로 기록하지 않는다', () {
      detector.onSample(const Snapshot(ssid: 'demo', bssid: ap1Five, frequency: 5745), 1000, 1000);
      expectTypes([]);
    });

    test('끊김과 재연결', () {
      detector
        ..onDisconnected(2000, 2000)
        ..onDisconnected(2050, 2050);
      sample(ap2Five, 4500);
      expectTypes([EventType.disconnected, EventType.reconnected]);
      expect(records.last.gapMs, 2500);
    });

    test('SSID 변경', () {
      sample(ap2Five, 1000, ssid: 'other');
      detector.onDisconnected(2000, 2000);
      sample(ap1Five, 2800);
      expectTypes([EventType.ssidChanged, EventType.disconnected, EventType.ssidChanged]);
      expect([records[1].gapMs, records[3].gapMs], [-1, 800]);
    });

    test('어느 AP인지 모르면 로밍이나 SSID 변경으로 판정하지 않는다', () {
      detector.onDisconnected(1000, 1000);
      sample('', 1500, ssid: '');
      sample(ap2Five, 2000);
      detector.onDisconnected(3000, 3000);
      sample('', 3400, ssid: '');
      detector.onDisconnected(4000, 4000);
      sample('', 4900, ssid: '');
      expectTypes([
        for (var i = 0; i < 3; i++) ...[EventType.disconnected, EventType.reconnected],
      ]);
      expect([for (final r in records.skip(1)) r.gapMs], [-1, 500, -1, 400, -1, 900]);
      expect(records.map((r) => r.verdict), everyElement(isNull));
    });

    test('한 번의 전환은 한 번만 센다', () {
      sample(ap1Two, 1000);
      sample(ap2Five, 2000);
      detector.onDisconnected(3000, 3000);
      sample(ap1Five, 3500);
      final counts = countVerdicts(records);
      expect(counts[Verdict.roaming], (kept: 1, lost: 1));
      expect(counts[Verdict.bandSteering], (kept: 1, lost: 0));
      records.add(const LogRecord(5000, EventType.monitorStart));
      expect(countVerdicts(records)[Verdict.roaming], (kept: 0, lost: 0));
    });
  });

  group('영상 멈춤', () {
    test('멈춘 시간과 건너뛴 분량', () {
      final meter = FreezeMeter();
      for (var i = 0; i <= 60; i++) {
        expect(meter.onFrame(i * 1000 ~/ 30), -1);
      }
      expect(meter.onFrame(3033), 1033);
      expect(meter.describe(1033), '영상이 약 1.0초 멈춤 = 약 30프레임을 건너뛴 분량 (초당 30프레임(30fps) 기준 추정)');
    });

    test('fps를 모르면 시간만 적는다', () {
      final meter = FreezeMeter()..onFrame(0);
      expect(meter.end(1200), 1200);
      expect(meter.describe(1200), '영상이 약 1.2초 멈춤');
      expect(meter.end(9000), -1);
    });
  });

  test('AP 등록 내용 읽기', () {
    final parsed = parseAps('# 6GHz ch1\r\nA:B:c:0:00:1=Agent1\r\n# 메모\n$ap1Five=\nxx=AP\n');
    expect(parsed.keys, ['0a:0b:0c:00:00:01']);
    expect(parsed.values.single.name, 'Agent1');
    expect(parsed.values.single.frequency, 5955);
  });

  test('채널과 주파수', () {
    expect([2437, 2484, 5180, 5745, 5935, 5955].map(channelOf), [6, 14, 36, 149, 2, 1]);
    expect(frequencyOf('2.4GHz', 6), 2437);
    expect(frequencyOf('5GHz', 6), 0);
    expect(isRandomized('0a:00:00:00:00:01'), isTrue);
    expect(isRandomized('0c:00:00:00:00:01'), isFalse);
  });

  test('CSV 열 수와 수식 방지', () {
    final columns = csvHeader.split(',');
    expect(columns.length, 40);
    const info = Snapshot(ssid: '=cmd', bssid: ap1Five, frequency: 5180);
    for (final r in const [
      LogRecord(0, EventType.monitorStart),
      LogRecord(0, EventType.videoFreeze, info: info, gapMs: 700),
      LogRecord(0, EventType.reconnected, info: info, prev: info, gapMs: 300),
    ]) {
      final line = toCsv(r, 'model', 'iOS');
      final cells = line.substring(1, line.length - 1).split('","');
      expect(cells.length, columns.length);
      if (r.type != EventType.videoFreeze) continue;
      expect(cells[columns.indexOf('SSID')], "'=cmd");
      expect(cells[columns.indexOf('채널')], '36');
      expect(cells[columns.indexOf('영상멈춤(ms)')], '700');
      expect(cells[columns.indexOf('끊김시간(ms)')], '');
    }
  });

  test('로그와 설정은 앱을 다시 켜도 남는다', () {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = File('${dir.path}/events.jsonl');
    LogStore(log).append(
      const LogRecord(1, EventType.connected, info: Snapshot(ssid: 'demo', bssid: ap1Five)),
    );
    log.writeAsStringSync('깨진 줄\n', mode: FileMode.append);
    final store = LogStore(log);
    expect(store.records.single.info!.bssid, ap1Five);
    expect(store.lastError, isNotEmpty);

    final file = File('${dir.path}/settings.json');
    expect(Settings(file).showVideo, isFalse);
    Settings(file)
      ..apText = '$ap1Five=AP1'
      ..showVideo = true;
    expect(Settings(file).aps[ap1Five]!.name, 'AP1');
    expect(Settings(file).showVideo, isTrue);
  });

  test('영상 주소 형식', () {
    for (final url in [defaultStreamUrl, 'udp://@:5000', 'UDP://192.168.1.179@:5000']) {
      expect(isStreamUrl(url), isTrue, reason: url);
    }
    for (final url in ['udp://192.168.1.179:5000', 'udp://@', 'http://192.168.1.179']) {
      expect(isStreamUrl(url), isFalse, reason: url);
    }
  });
}
