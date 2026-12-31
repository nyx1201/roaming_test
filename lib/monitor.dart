import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core.dart';
import 'native.dart';
import 'store.dart';

/// iOS가 보낸 Wi-Fi 상태로 이벤트를 판정해 기록한다.
class Monitor extends ChangeNotifier {
  Monitor(this.log, this.settings, this.device) {
    _events = Native.events.listen(_onEvent);
  }

  /// Wi-Fi가 끊겨서 경로가 바뀐 것인지 알기 위해 기다리는 시간.
  static const _pathSettle = Duration(seconds: 1);
  static const _noInfoLimitMs = 3000;

  final LogStore log;
  final Settings settings;
  final String device;
  late final StreamSubscription<Map<Object?, Object?>> _events;

  bool running = false;
  bool visible = true; // 앱 화면이 보이는지
  LogRecord? popup; // X를 누를 때까지 보여 줄 끊김 또는 SSID 변경

  EventDetector _detector = EventDetector((_, _, _, _, _, _) {});
  String? _path;
  ({int wall, int elapsed})? _noInfoSince; // Wi-Fi는 연결됐는데 SSID를 읽지 못하기 시작한 때
  bool? _readable; // 이번 측정에서 SSID를 읽을 수 있는지. 아직 모르면 null
  bool noInfo = false;

  Snapshot? get current => running ? _detector.current : null;

  Future<void> start() async {
    if (running) return;
    _detector = EventDetector(_record);
    _path = null;
    _noInfoSince = null;
    _readable = null;
    noInfo = false;
    running = true;
    add(LogRecord(_now(), EventType.monitorStart, detail: device));
    await Native.start();
  }

  Future<void> stop() async {
    if (!running) return;
    final last = _detector.current;
    running = false;
    add(LogRecord(_now(), EventType.monitorStop, info: last, apName: _apName(last)));
    await Native.stop();
  }

  void closePopup() {
    popup = null;
    notifyListeners();
  }

  void add(LogRecord record) {
    log.append(record);
    if (record.type == EventType.disconnected || record.type == EventType.ssidChanged) {
      popup = record;
      if (!visible) {
        final (title, body) = popupText(record);
        unawaited(Native.notify(title, body));
      }
    }
    notifyListeners();
  }

  void onFreeze(int frozenMs, String detail) {
    if (!running) return;
    add(
      LogRecord(
        _now() - frozenMs,
        EventType.videoFreeze,
        info: current,
        apName: _apName(current),
        gapMs: frozenMs,
        detail: '$detail ※기록된 값은 화면이 멈춘 시간이며, 로밍 시간이 아닙니다.',
      ),
    );
  }

  @override
  void dispose() {
    _events.cancel();
    super.dispose();
  }

  void _onEvent(Map<Object?, Object?> e) {
    if (!running) return;
    switch (e['type']) {
      case 'link':
        _onLink(e);
      case 'path':
        _onPath(e['name'] as String, e['wall'] as int);
    }
  }

  void _onLink(Map<Object?, Object?> e) {
    final wall = e['wall'] as int, elapsed = e['elapsed'] as int;
    final ssid = e['ssid'] as String?;
    if (e['wifi'] != true) {
      // 읽을 수 있는지 알기 전에 끊겨도, 연결됐던 것은 남긴다.
      if (_readable == null) _onUnread();
      _noInfoSince = null;
      noInfo = false;
      _detector.onDisconnected(wall, elapsed);
      notifyListeners();
      return;
    }
    final bssid = normalizeMac(e['bssid'] as String? ?? '');
    if (ssid == null || bssid.isEmpty) {
      // Wi-Fi는 연결돼 있으므로 끊김이 아니다. 계속되면 권한 문제로 보고 알린다.
      final since = _noInfoSince ??= (wall: wall, elapsed: elapsed);
      final failed = _readable == false || elapsed - since.elapsed >= _noInfoLimitMs;
      // 읽은 적이 있으면 잠시 못 읽는 것이므로, 다시 읽을 때까지 기다린다.
      if (failed && _readable != true) {
        _readable = false;
        _onUnread();
      }
      if (failed != noInfo) {
        noInfo = failed;
        notifyListeners();
      }
      return;
    }
    _noInfoSince = null;
    _readable = true;
    final before = _detector.current;
    final wasNoInfo = noInfo;
    noInfo = false;
    final s = Snapshot(
      ssid: ssid,
      bssid: bssid,
      frequency: settings.aps[bssid]?.frequency ?? 0,
      mac: settings.mac,
      security: e['security'] as String? ?? '',
      ip: e['ip'] as String? ?? '',
      gateway: e['gateway'] as String? ?? '',
    );
    _detector
      ..aps = settings.aps
      ..onSample(s, wall, elapsed);
    // 0.25초마다 오므로 화면에 보이는 값이 달라졌을 때만 다시 그린다.
    if (wasNoInfo || before == null || before.ip != s.ip || before.frequency != s.frequency) {
      notifyListeners();
    }
  }

  /// 어느 AP인지 모르는 채로 연결만 알린다. 시각은 연결된 것을 처음 안 때이다.
  void _onUnread() {
    final since = _noInfoSince;
    if (since == null) return;
    _detector.onSample(
      Snapshot(ssid: '', bssid: '', mac: settings.mac),
      since.wall,
      since.elapsed,
    );
  }

  void _onPath(String after, int wall) {
    final before = _path;
    _path = after;
    if (after == before || (before == null && after == 'Wi-Fi')) return;
    final detector = _detector;
    Timer(_pathSettle, () {
      if (!running || detector != _detector) return;
      final wifi = _detector.current;
      final state = after == 'Wi-Fi'
          ? ''
          : wifi == null
          ? ' (Wi-Fi 연결 없음)'
          : ' (Wi-Fi 연결은 유지 중)';
      add(
        LogRecord(
          wall,
          EventType.dataPathChanged,
          info: wifi,
          apName: _apName(wifi),
          detail: before == null ? '측정 시작 시 데이터 경로: $after$state' : '$before → $after$state',
        ),
      );
    });
  }

  void _record(
    EventType type,
    Snapshot info,
    Snapshot? prev,
    int gapMs,
    String detail,
    int wall,
  ) => add(
    LogRecord(
      wall,
      type,
      info: info,
      apName: _apName(info),
      prev: prev,
      prevApName: _apName(prev),
      gapMs: gapMs,
      detail: detail,
    ),
  );

  String _apName(Snapshot? s) => settings.aps[s?.bssid]?.name ?? '';

  static int _now() => DateTime.now().millisecondsSinceEpoch;
}

/// 팝업과 알림의 제목과 내용.
(String, String) popupText(LogRecord r) {
  final s = r.info!;
  if (!s.identified) return ('WiFi Disconnect', '${r.timeText}\nSSID/BSSID: 읽을 수 없음');
  final name = r.apName.isEmpty ? '' : ' [${r.apName}]';
  final (title, what) = r.type == EventType.ssidChanged
      ? ('WiFi SSID 변경', '${r.prev!.ssid} → ${s.ssid}')
      : ('WiFi Disconnect', 'SSID: ${s.ssid}');
  return (title, '${r.timeText}\n$what\nBSSID: ${s.bssid}$name\n${describeChannel(s.frequency)}');
}
