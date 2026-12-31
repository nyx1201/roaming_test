/// 이벤트 로그 파일, CSV 내보내기, 설정 저장.
library;

import 'dart:convert';
import 'dart:io';

import 'core.dart';

const defaultStreamUrl = 'rtsp://192.168.1.179:8554/live';

final _streamUrlFormat = RegExp(r'^(rtsp://.+|udp://[^@]*@[^@]*:\d{1,5})$', caseSensitive: false);

/// 재생할 수 있는 주소 형식인지. UDP에서 '@'가 빠지면 VLC가 적은 포트가 아니라 1234번에서 기다리므로 받지 않는다.
bool isStreamUrl(String url) => _streamUrlFormat.hasMatch(url);

/// 안드로이드·리눅스 앱과 열 이름·순서가 같아 결과를 한 표로 합칠 수 있다.
/// 'Android버전' 열에는 iOS 버전이 들어간다.
const csvHeader =
    '시각,시각(epoch ms),이벤트코드,이벤트명,'
    'SSID,BSSID,AP이름,단말MAC,MAC출처,MAC종류,'
    '대역,채널,주파수(MHz),대역폭(MHz),RSSI(dBm),'
    '링크속도(Mbps),송신속도(Mbps),수신속도(Mbps),Wi-Fi규격,보안,'
    'IP,게이트웨이,인터페이스,AP MLD MAC,MLO링크,'
    '이전SSID,이전BSSID,이전AP이름,이전대역,이전채널,이전주파수(MHz),이전RSSI(dBm),이전MLO링크,'
    '끊김시간(ms),단말모델,Android버전,상세,판정,전환방식,영상멈춤(ms)';

final _integer = RegExp(r'^-?\d+$');

String _cell(String v) {
  // SSID는 외부에서 정해지는 값이므로 표 계산 프로그램이 수식으로 실행하지 않게 막는다.
  final formula = v.isNotEmpty && '=+-@'.contains(v[0]) && !_integer.hasMatch(v);
  return '"${formula ? "'" : ''}${v.replaceAll('"', '""')}"';
}

/// 대역, 채널, 주파수. 등록하지 않았으면 빈 칸.
List<String> _channel(int mhz) =>
    mhz == 0 ? ['', '', ''] : [bandOf(mhz), '${channelOf(mhz)}', '$mhz'];

/// 열 순서는 [csvHeader]와 같아야 한다. iOS가 주지 않는 값은 빈 칸으로 둔다.
String toCsv(LogRecord r, String model, String system) {
  final s = r.info, p = r.prev, verdict = r.verdict;
  final freeze = r.type == EventType.videoFreeze;
  final registered = (s?.frequency ?? 0) != 0 || (p?.frequency ?? 0) != 0;
  return [
    r.timeText,
    '${r.time}',
    r.type.code,
    r.type.label,
    if (s == null)
      ...List.filled(21, '')
    else ...[
      s.ssid,
      s.bssid,
      r.apName,
      s.mac,
      s.mac.isEmpty ? '미확인' : '수동입력',
      s.mac.isEmpty
          ? ''
          : isRandomized(s.mac)
          ? '랜덤'
          : '고정(기기)',
      ..._channel(s.frequency),
      ...List.filled(6, ''), // 대역폭, RSSI, 속도 3개, 규격
      s.security,
      s.ip,
      s.gateway,
      'en0',
      '', // AP MLD MAC
      '', // MLO링크
    ],
    if (p == null)
      ...List.filled(8, '')
    else ...[p.ssid, p.bssid, r.prevApName, ..._channel(p.frequency), '', ''],
    freeze || r.gapMs < 0 ? '' : '${r.gapMs}',
    model,
    system,
    [
      if (r.detail.isNotEmpty) r.detail,
      if (registered) '※대역·채널은 측정값이 아니라 앱에 등록한 값',
    ].join(' '),
    verdict?.label ?? '',
    verdict == null
        ? ''
        : r.gapMs < 0
        ? '끊김 없음'
        : '끊김 후 재연결',
    freeze ? '${r.gapMs}' : '',
  ].map(_cell).join(',');
}

/// 이벤트를 발생 즉시 파일에 덧붙인다.
class LogStore {
  LogStore(this._file) {
    if (!_file.existsSync()) return;
    final List<String> lines;
    try {
      lines = _file.readAsLinesSync();
    } on FileSystemException catch (e) {
      lastError = '로그 파일 읽기 실패: ${e.message}';
      return;
    }
    for (final line in lines) {
      if (line.isEmpty) continue;
      try {
        records.add(LogRecord.fromJson(jsonDecode(line) as Map<String, dynamic>));
      } on Object {
        lastError = '읽을 수 없는 로그 줄이 있어 건너뛰었습니다.';
      }
    }
  }

  final File _file;
  final List<LogRecord> records = [];
  String lastError = '';

  void append(LogRecord record) {
    records.add(record);
    try {
      _file.writeAsStringSync('${jsonEncode(record.toJson())}\n', mode: FileMode.append, flush: true);
    } on FileSystemException catch (e) {
      lastError = '로그 저장 실패: ${e.message}';
    }
  }

  void clear() {
    try {
      if (_file.existsSync()) _file.deleteSync();
    } on FileSystemException catch (e) {
      lastError = '로그 파일을 삭제하지 못했습니다: ${e.message}';
      return;
    }
    records.clear();
    lastError = '';
  }

  /// 실패하면 [FileSystemException]을 던진다.
  void exportCsv(File file, String model, String system) {
    // 맨 앞의 BOM은 Excel에서 한글이 깨지지 않게 한다.
    final lines = [csvHeader, for (final r in records) toCsv(r, model, system), ''];
    file.writeAsStringSync('\uFEFF${lines.join('\r\n')}', flush: true);
  }
}

class Settings {
  Settings(this._file) {
    if (!_file.existsSync()) return;
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      _apText = j['apText'] as String;
      _mac = j['mac'] as String;
      _streamUrl = j['streamUrl'] as String;
      _showVideo = j['showVideo'] as bool;
      _lastCsv = j['lastCsv'] as String;
    } on Object catch (e) {
      stderr.writeln('설정 파일을 읽지 못해 기본값을 씁니다: $e');
    }
    _aps = parseAps(_apText);
  }

  final File _file;
  String _apText = '';
  Map<String, ApEntry> _aps = {};
  String _mac = '';
  String _streamUrl = defaultStreamUrl;
  bool _showVideo = false;
  String _lastCsv = '';

  Map<String, ApEntry> get aps => _aps;
  set apText(String v) {
    _apText = v;
    _aps = parseAps(v);
    _save();
  }

  /// 직접 입력한 단말 MAC. 없으면 ''.
  String get mac => _mac;
  set mac(String v) {
    _mac = v;
    _save();
  }

  String get streamUrl => _streamUrl;
  set streamUrl(String v) {
    _streamUrl = v;
    _save();
  }

  bool get showVideo => _showVideo;
  set showVideo(bool v) {
    _showVideo = v;
    _save();
  }

  /// 가장 최근에 저장한 CSV의 파일 이름. 앱 폴더의 경로는 업데이트할 때 바뀌므로 이름만 둔다.
  String get lastCsv => _lastCsv;
  set lastCsv(String v) {
    _lastCsv = v;
    _save();
  }

  void _save() {
    try {
      _file.writeAsStringSync(
        jsonEncode({
          'apText': _apText,
          'mac': _mac,
          'streamUrl': _streamUrl,
          'showVideo': _showVideo,
          'lastCsv': _lastCsv,
        }),
        flush: true,
      );
    } on FileSystemException catch (e) {
      stderr.writeln('설정을 저장하지 못했습니다. 이번 실행에만 적용됩니다: $e');
    }
  }
}
