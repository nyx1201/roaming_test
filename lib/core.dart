/// 이벤트 판정, 로그 한 건, 영상 멈춤 계산. 화면이나 iOS 기능에 의존하지 않는다.
library;

import 'dart:collection';
import 'dart:math';

/// 이벤트 종류. [code]는 안드로이드·리눅스 앱의 CSV와 같다.
enum EventType {
  monitorStart('MONITOR_START', '측정 시작', 0xFF616161),
  monitorStop('MONITOR_STOP', '측정 종료', 0xFF616161),
  connected('CONNECTED', 'Wi-Fi 연결', 0xFF2E7D32),
  reconnected('RECONNECTED', 'Wi-Fi 재연결', 0xFF2E7D32),
  disconnected('DISCONNECTED', 'Wi-Fi 끊김 (최종 접속 정보)', 0xFFC62828),
  ssidChanged('SSID_CHANGED', 'SSID 변경', 0xFFAD1457),
  apRoaming('AP_ROAMING', 'AP(Agent) 간 로밍', 0xFF1565C0),
  bandSteering('BAND_STEERING', '밴드 스티어링 (동일 AP)', 0xFF6A1B9A),
  apInternalSwitch('AP_INTERNAL_SWITCH', '동일 AP 내 BSSID 전환', 0xFF6A1B9A),
  bssidChanged('BSSID_CHANGED', 'BSSID 전환 (AP 구분 미확인)', 0xFF1565C0),
  bandChanged('BAND_CHANGED', '주파수 대역 변경', 0xFFE65100),
  channelChanged('CHANNEL_CHANGED', '채널 변경', 0xFFE65100),
  videoFreeze('VIDEO_FREEZE', '영상 멈춤', 0xFF00838F),
  dataPathChanged('DATA_PATH_CHANGED', '데이터 경로 변경', 0xFF6D4C41);

  const EventType(this.code, this.label, this.color);

  final String code;
  final String label;
  final int color;

  static EventType? fromCode(Object? code) {
    for (final type in values) {
      if (type.code == code) return type;
    }
    return null;
  }
}

/// 연결을 유지한 채 바뀌었을 때 [event]로 기록한다.
enum Verdict {
  roaming('AP(Agent) 간 로밍', EventType.apRoaming),
  bandSteering('밴드 스티어링', EventType.bandSteering),
  sameBandSwitch('동일 AP 내 같은 대역 전환', EventType.apInternalSwitch),
  // iOS는 대역을 알려 주지 않으므로, 등록하지 않았으면 같은 대역이라고 추측하지 않는다.
  sameApUnknownBand('동일 AP 내 전환 (대역 미등록)', EventType.apInternalSwitch),
  unknown('AP 구분 미확인', EventType.bssidChanged);

  const Verdict(this.label, this.event);

  final String label;
  final EventType event;
}

String bandOf(int mhz) {
  if (mhz >= 2412 && mhz <= 2484) return '2.4GHz';
  if (mhz >= 5160 && mhz <= 5885) return '5GHz';
  if (mhz == 5935 || (mhz >= 5955 && mhz <= 7115)) return '6GHz';
  return '알 수 없음';
}

/// 알 수 없는 주파수면 0.
int channelOf(int mhz) => switch (bandOf(mhz)) {
  '2.4GHz' => mhz == 2484 ? 14 : (mhz - 2407) ~/ 5,
  '5GHz' => (mhz - 5000) ~/ 5,
  '6GHz' => mhz == 5935 ? 2 : (mhz - 5950) ~/ 5,
  _ => 0,
};

/// 채널에 해당하는 주파수(MHz). 없는 채널이면 0.
int frequencyOf(String band, int channel) {
  final mhz = switch (band) {
    '2.4GHz' => channel == 14 ? 2484 : 2407 + channel * 5,
    '5GHz' => 5000 + channel * 5,
    '6GHz' => channel == 2 ? 5935 : 5950 + channel * 5,
    _ => 0,
  };
  return bandOf(mhz) == band && channelOf(mhz) == channel ? mhz : 0;
}

String describeChannel(int mhz) =>
    mhz == 0 ? '채널 미등록' : '${bandOf(mhz)} ch${channelOf(mhz)} (${mhz}MHz)';

final _mac = RegExp(r'^([0-9a-f]{2}:){5}[0-9a-f]{2}$');

/// 소문자 두 자리 표기로 맞춘다. iOS는 앞의 0을 빼고 주기도 한다. MAC이 아니면 빈 문자열.
String normalizeMac(String text) {
  final mac = text.trim().toLowerCase().split(':').map((part) => part.padLeft(2, '0')).join(':');
  return _mac.hasMatch(mac) ? mac : '';
}

/// 첫 바이트의 0x02 비트(로컬 관리 주소)가 켜져 있으면 랜덤 MAC이다.
bool isRandomized(String mac) => int.parse(mac.substring(0, 2), radix: 16) & 0x02 != 0;

/// 등록한 BSSID 하나. 모르는 이름은 '', 모르는 주파수는 0.
class ApEntry {
  const ApEntry(this.name, this.frequency);

  final String name;
  final int frequency;
}

final _channelNote = RegExp(r'^#\s*(2\.4|5|6)\s*GHz\s*ch\s*(\d+)', caseSensitive: false);

/// 한 줄에 "BSSID=AP이름" 하나. 바로 윗줄의 "# 5GHz ch36"을 그 BSSID의 대역·채널로 읽는다.
///
/// 안드로이드 앱의 'AP 이름 등록' 창에 나오는 형식과 같아서 그대로 붙여 넣을 수 있다.
Map<String, ApEntry> parseAps(String text) {
  final aps = <String, ApEntry>{};
  var frequency = 0;
  for (final line in text.split('\n')) {
    final note = _channelNote.firstMatch(line.trim());
    if (note != null) {
      frequency = frequencyOf('${note[1]}GHz', int.parse(note[2]!));
      continue;
    }
    final eq = line.indexOf('=');
    if (eq < 0) continue;
    final bssid = normalizeMac(line.substring(0, eq));
    final name = line.substring(eq + 1).trim();
    if (bssid.isNotEmpty && (name.isNotEmpty || frequency != 0)) {
      aps[bssid] = ApEntry(name, frequency);
    }
    frequency = 0;
  }
  return aps;
}

/// 특정 순간의 Wi-Fi 연결 정보. 모르는 숫자는 0, 모르는 글자는 ''.
///
/// 앱 서명에 권한이 없으면 연결된 것만 알 수 있다. 이때는 SSID와 BSSID가 모두 ''이다.
class Snapshot {
  const Snapshot({
    required this.ssid,
    required this.bssid,
    this.frequency = 0,
    this.mac = '',
    this.security = '',
    this.ip = '',
    this.gateway = '',
  });

  factory Snapshot.fromJson(Map<String, dynamic> j) => Snapshot(
    ssid: j['ssid'] as String,
    bssid: j['bssid'] as String,
    frequency: j['frequency'] as int,
    mac: j['mac'] as String,
    security: j['security'] as String,
    ip: j['ip'] as String,
    gateway: j['gateway'] as String,
  );

  final String ssid;
  final String bssid;
  final int frequency; // MHz. iOS가 준 값이 아니라 등록한 값이다
  final String mac; // 직접 입력한 값
  final String security;
  final String ip;
  final String gateway;

  /// 어느 AP에 연결됐는지 아는지.
  bool get identified => bssid.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'ssid': ssid,
    'bssid': bssid,
    'frequency': frequency,
    'mac': mac,
    'security': security,
    'ip': ip,
    'gateway': gateway,
  };
}

/// 등록된 이름으로만 같은 AP인지 판단한다. SSID가 다르거나 BSSID가 그대로면 null.
Verdict? verdictOf(Snapshot a, String nameA, Snapshot b, String nameB) {
  if (a.ssid != b.ssid || a.bssid == b.bssid) return null;
  if (nameA.isEmpty || nameB.isEmpty) return Verdict.unknown;
  if (nameA != nameB) return Verdict.roaming;
  if (a.frequency == 0 || b.frequency == 0) return Verdict.sameApUnknownBand;
  return bandOf(a.frequency) == bandOf(b.frequency)
      ? Verdict.sameBandSwitch
      : Verdict.bandSteering;
}

class LogRecord {
  const LogRecord(
    this.time,
    this.type, {
    this.info,
    this.apName = '',
    this.prev,
    this.prevApName = '',
    this.gapMs = -1,
    this.detail = '',
  });

  /// 모르는 이벤트이거나 형식이 다르면 예외를 던진다.
  factory LogRecord.fromJson(Map<String, dynamic> j) {
    final info = j['info'] as Map<String, dynamic>?;
    final prev = j['prev'] as Map<String, dynamic>?;
    return LogRecord(
      j['time'] as int,
      EventType.fromCode(j['type'])!,
      info: info == null ? null : Snapshot.fromJson(info),
      apName: j['apName'] as String,
      prev: prev == null ? null : Snapshot.fromJson(prev),
      prevApName: j['prevApName'] as String,
      gapMs: j['gapMs'] as int,
      detail: j['detail'] as String,
    );
  }

  final int time; // epoch ms
  final EventType type;
  final Snapshot? info;
  final String apName;
  final Snapshot? prev;
  final String prevApName;
  final int gapMs; // 재연결이면 끊김 시간, 영상 멈춤이면 멈춘 시간, 그 밖에는 -1
  final String detail;

  Map<String, dynamic> toJson() => {
    'time': time,
    'type': type.code,
    'info': info?.toJson(),
    'apName': apName,
    'prev': prev?.toJson(),
    'prevApName': prevApName,
    'gapMs': gapMs,
    'detail': detail,
  };

  /// BSSID와 대역이 함께 바뀌면 두 건이 기록되므로 BSSID 쪽에만 판정을 준다.
  Verdict? get verdict {
    final a = prev, b = info;
    if (a == null || b == null) return null;
    if (type == EventType.bandChanged || type == EventType.channelChanged) return null;
    return verdictOf(a, prevApName, b, apName);
  }

  String get timeText {
    final t = DateTime.fromMillisecondsSinceEpoch(time);
    String two(int v) => '$v'.padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.${'${t.millisecond}'.padLeft(3, '0')}';
  }
}

/// 가장 최근 측정의 횟수. kept는 끊김 없음, lost는 끊김 후 재연결.
Map<Verdict, ({int kept, int lost})> countVerdicts(List<LogRecord> records) {
  final counts = {for (final v in Verdict.values) v: (kept: 0, lost: 0)};
  for (final r in records.reversed) {
    if (r.type == EventType.monitorStart) break;
    final v = r.verdict;
    if (v == null) continue;
    final n = counts[v]!;
    counts[v] = r.gapMs < 0
        ? (kept: n.kept + 1, lost: n.lost)
        : (kept: n.kept, lost: n.lost + 1);
  }
  return counts;
}

typedef DetectorListener =
    void Function(
      EventType type,
      Snapshot info,
      Snapshot? prev,
      int gapMs,
      String detail,
      int wall,
    );

/// 연속된 연결 정보를 비교해 이벤트를 판정한다.
///
/// 안드로이드 앱의 0.3초 안정화 대기는 BSSID와 주파수가 따로 갱신되기 때문에 있는 것이다.
/// iOS는 BSSID 하나만 주므로 여기에는 없다.
class EventDetector {
  EventDetector(this._listener);

  final DetectorListener _listener;
  Map<String, ApEntry> aps = {};
  Snapshot? current; // 연결 중이 아니면 null
  Snapshot? _last; // 끊기기 직전의 정보
  int _lostAt = 0;

  void onSample(Snapshot s, int wall, int elapsed) {
    final cur = current;
    current = s;
    if (cur == null) {
      _connect(s, wall, elapsed);
    } else if (!cur.identified) {
      // 같은 연결의 정보를 뒤늦게 읽은 것이므로 전환이 아니다.
    } else if (cur.ssid != s.ssid) {
      _listener(
        EventType.ssidChanged,
        s,
        cur,
        -1,
        '${_ssidDelta(cur, s)} (끊김 신호 없음), ${_channelDelta(cur, s)}',
        wall,
      );
    } else if (cur.bssid != s.bssid) {
      _listener(
        _verdict(cur, s).event,
        s,
        cur,
        -1,
        '${_bssidDelta(cur, s)}, ${_channelDelta(cur, s)}',
        wall,
      );
      if (cur.frequency != 0 && s.frequency != 0 && cur.frequency != s.frequency) {
        final same = bandOf(cur.frequency) == bandOf(s.frequency);
        _listener(
          same ? EventType.channelChanged : EventType.bandChanged,
          s,
          cur,
          -1,
          _channelDelta(cur, s),
          wall,
        );
      }
    }
  }

  void onDisconnected(int wall, int elapsed) {
    final last = current;
    if (last == null) return;
    _last = last;
    _lostAt = elapsed;
    current = null;
    final detail = last.identified ? '끊기기 직전 접속 정보' : _unread;
    _listener(EventType.disconnected, last, null, -1, detail, wall);
  }

  void _connect(Snapshot s, int wall, int elapsed) {
    final last = _last;
    if (last == null) {
      _listener(EventType.connected, s, null, -1, s.identified ? '' : _unread, wall);
      return;
    }
    final gap = elapsed - _lostAt;
    if (!last.identified || !s.identified) {
      final detail = '끊김 시간 ${gap}ms, $_unread. 같은 AP인지 알 수 없음';
      _listener(EventType.reconnected, s, last, gap, detail, wall);
      return;
    }
    final what = last.ssid != s.ssid
        ? _ssidDelta(last, s)
        : last.bssid == s.bssid
        ? '같은 BSSID로 재연결'
        : '${_verdict(last, s).label}: ${_bssidDelta(last, s)}';
    final channel = last.frequency == s.frequency ? '' : ', ${_channelDelta(last, s)}';
    _listener(
      last.ssid == s.ssid ? EventType.reconnected : EventType.ssidChanged,
      s,
      last,
      gap,
      '끊김 시간 ${gap}ms, $what$channel',
      wall,
    );
  }

  String _name(String bssid) => aps[bssid]?.name ?? '';

  /// 같은 SSID에서 BSSID가 바뀌었을 때만 부른다.
  Verdict _verdict(Snapshot a, Snapshot b) => verdictOf(a, _name(a.bssid), b, _name(b.bssid))!;

  String _named(String bssid) => _name(bssid).isEmpty ? bssid : '${_name(bssid)}[$bssid]';

  String _bssidDelta(Snapshot a, Snapshot b) => '${_named(a.bssid)} → ${_named(b.bssid)}';
}

const _unread = 'SSID/BSSID를 읽지 못함';

String _ssidDelta(Snapshot a, Snapshot b) => 'SSID ${a.ssid} → ${b.ssid}';

String _channelDelta(Snapshot a, Snapshot b) =>
    '${describeChannel(a.frequency)} → ${describeChannel(b.frequency)}';

/// 영상 프레임 사이의 간격으로 화면이 멈춘 시간과 영상의 fps를 잰다.
class FreezeMeter {
  static const minMs = 200; // 이보다 짧은 간격은 평소의 프레임 간격과 구분하기 어렵다
  static const _window = 120;
  static const _minSamples = 30;

  final _intervals = ListQueue<int>();
  int? _last;

  /// 직전 프레임 이후 멈춰 있던 시간, 멈춤이 아니면 -1.
  int onFrame(int now) {
    final last = _last;
    final gap = _gap(now);
    if (last != null && gap < 0) {
      _intervals.addLast(now - last);
      if (_intervals.length > _window) _intervals.removeFirst();
    }
    _last = now;
    return gap;
  }

  /// 측정을 끝낸다. 아직 멈춰 있었으면 그 시간, 아니면 -1.
  int end(int now) {
    final gap = _gap(now);
    _last = null;
    return gap;
  }

  String describe(int frozenMs) {
    final text = '영상이 약 ${(frozenMs / 1000).toStringAsFixed(1)}초 멈춤';
    final total = _intervals.fold(0, (sum, v) => sum + v);
    // fps를 아직 모르면 지어내지 않는다.
    if (_intervals.length < _minSamples || total == 0) return text;
    final fps = 1000 * _intervals.length / total;
    // 멈춤이 없어도 프레임 사이에 한 간격은 있으므로 하나를 뺀다.
    final frames = max(1, (frozenMs * fps / 1000).round() - 1);
    return '$text = 약 $frames프레임을 건너뛴 분량 '
        '(초당 ${fps.round()}프레임(${fps.round()}fps) 기준 추정)';
  }

  int _gap(int now) {
    final last = _last;
    return last == null || now - last < minMs ? -1 : now - last;
  }
}
