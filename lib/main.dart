import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'monitor.dart';
import 'native.dart';
import 'store.dart';
import 'video.dart';

const _primary = Color(0xFF1565C0);
const _primaryDark = Color(0xFF0D47A1);
const _steering = Color(0xFF6A1B9A);
const _good = Color(0xFF2E7D32);
const _fair = Color(0xFFC75B00);
const _bad = Color(0xFFC62828);
const _inactive = Color(0xFF78828F);
const _text = Color(0xFF1B2430);
const _textSub = Color(0xFF5F6B7A);
const _outline = Color(0xFFDCE3ED);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final info = await Native.info();
  final settings = Settings(File('${info['private']}/settings.json'));
  final log = LogStore(File('${info['private']}/events.jsonl'));
  runApp(
    MaterialApp(
      title: 'Wi-Fi 로밍 모니터',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _primary),
        scaffoldBackgroundColor: const Color(0xFFEEF2F8),
        textTheme: ThemeData.light().textTheme.apply(bodyColor: _text, displayColor: _text),
        appBarTheme: const AppBarTheme(
          backgroundColor: _primary,
          foregroundColor: Colors.white,
        ),
      ),
      home: HomePage(
        monitor: Monitor(log, settings, '${info['model']}, ${info['system']}'),
        model: info['model']!,
        system: info['system']!,
        documents: info['documents']!,
      ),
    ),
  );
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.monitor,
    required this.model,
    required this.system,
    required this.documents,
  });

  final Monitor monitor;
  final String model;
  final String system;
  final String documents;

  @override
  State<HomePage> createState() => _HomePageState();
}

enum _Menu {
  aps('AP 이름 등록'),
  mac('단말 MAC 직접 입력'),
  settings('앱 권한 설정 열기'),
  video('실시간 영상 표시'),
  stream('영상 주소 변경'),
  clear('로그 삭제');

  const _Menu(this.label);

  final String label;
}

class _HomePageState extends State<HomePage> {
  late final _video = VideoController(onFreeze: _monitor.onFreeze);
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<Map<Object?, Object?>> _events;
  bool _fullscreen = false;
  bool _asking = false; // 위치 안내 창이 떠 있는지
  String _location = 'precise';

  Monitor get _monitor => widget.monitor;
  Settings get _settings => widget.monitor.settings;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _monitor.visible = false;
        _video.stop();
      },
      onShow: () {
        _monitor.visible = true;
        _applyVideo();
        _refreshLocation();
      },
    );
    _events = Native.events.listen((e) {
      if (e['type'] == 'location') _refreshLocation();
    });
    _applyVideo();
    WidgetsBinding.instance.addPostFrameCallback((_) => _requireLocation());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _events.cancel();
    _video.dispose();
    super.dispose();
  }

  // ---- 영상 ----

  /// 영상을 끄면 영역도 숨기고, 서버에 접속하지 않는다.
  void _applyVideo() {
    if (_settings.showVideo) {
      _video.start(_settings.streamUrl);
    } else {
      _video.stop();
    }
  }

  void _setFullscreen(bool on) {
    setState(() => _fullscreen = on);
    SystemChrome.setEnabledSystemUIMode(on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(
      on ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : [],
    );
  }

  // ---- 측정 ----

  Future<void> _toggle() async {
    _video.endFreeze();
    if (_monitor.running) {
      await _monitor.stop();
    } else if (await _requireLocation()) {
      await Native.requestNotification();
      await _monitor.start();
    }
  }

  Future<void> _refreshLocation() async {
    final status = await Native.locationStatus();
    if (mounted) setState(() => _location = status);
  }

  /// 정확한 위치 권한이 없으면 허용을 요구하는 창을 띄운다. 준비되어 있으면 true.
  Future<bool> _requireLocation() async {
    await _refreshLocation();
    if (_location == 'precise') return true;
    if (!mounted || _asking) return false;
    final first = _location == 'undecided';
    _asking = true;
    final ok = await _confirm(
      title: '정확한 위치 필요',
      message: switch (_location) {
        'undecided' =>
          "SSID와 BSSID를 읽으려면 '정확한 위치' 권한이 필요합니다.\n\n"
              "다음 창에서 지도 위의 '정확한 위치: 켬'을 확인하고 '앱을 사용하는 동안 허용'을 눌러 주세요.",
        'off' =>
          '아이폰의 위치 서비스가 꺼져 있어 SSID와 BSSID를 읽을 수 없습니다.\n\n'
              '설정 > 개인정보 보호 및 보안 > 위치 서비스를 켜 주세요.',
        _ =>
          "SSID와 BSSID를 읽으려면 '정확한 위치' 권한이 필요합니다.\n\n"
              "설정 화면에서 위치 > '앱을 사용하는 동안'을 고르고 '정확한 위치'를 켜 주세요.",
      },
      action: first ? '권한 허용' : '설정 열기',
      cancel: '나중에',
    );
    _asking = false;
    if (ok) await (first ? Native.requestLocation() : Native.openSettings());
    return false;
  }

  List<String> _warnings() {
    final s = _monitor.current;
    return [
      if (_location != 'precise') "'정확한 위치' 권한이 없거나 위치 서비스가 꺼져 있어 SSID/BSSID를 읽을 수 없습니다.",
      if (_monitor.running && _monitor.noInfo)
        'Wi-Fi에 연결돼 있지만 SSID/BSSID를 읽지 못하고 있습니다. 정확한 위치 권한과 앱 서명의 '
            "'Access WiFi Information'을 확인하세요. 읽지 못하는 동안에는 로밍을 판정할 수 없습니다.",
      if (s != null && s.mac.isEmpty)
        'iOS는 앱에 단말 MAC을 알려 주지 않습니다. 메뉴 > 단말 MAC 직접 입력에서 입력하세요.'
      else if (s != null && isRandomized(s.mac))
        "랜덤 MAC을 사용 중입니다. 설정 > Wi-Fi > 현재 네트워크의 ⓘ에서 '비공개 Wi-Fi 주소'를 끄고,"
            ' 바뀐 주소를 다시 입력하세요.',
      if (_monitor.log.lastError.isNotEmpty) _monitor.log.lastError,
    ];
  }

  // ---- 메뉴 ----

  void _onMenu(_Menu item) {
    switch (item) {
      case _Menu.aps:
        _editAps();
      case _Menu.mac:
        _editMac();
      case _Menu.settings:
        Native.openSettings();
      case _Menu.video:
        setState(() => _settings.showVideo = !_settings.showVideo);
        _applyVideo();
      case _Menu.stream:
        _editStream();
      case _Menu.clear:
        _clearLog();
    }
  }

  Future<void> _editAps() async {
    final known = _settings.aps;
    final all = {
      ...known,
      for (final s in [_monitor.current, for (final r in _monitor.log.records) r.info])
        if (s != null && s.identified) s.bssid: known[s.bssid] ?? const ApEntry('', 0),
    };
    final order = all.keys.toList()
      ..sort((a, b) {
        final x = all[a]!.name, y = all[b]!.name;
        if (x.isEmpty != y.isEmpty) return x.isEmpty ? 1 : -1;
        return x == y ? a.compareTo(b) : x.compareTo(y);
      });
    final lines = [
      for (final bssid in order) ...[
        all[bssid]!.frequency == 0
            ? '# 대역·채널 미등록'
            : '# ${describeChannel(all[bssid]!.frequency)}',
        '$bssid=${all[bssid]!.name}',
      ],
    ];
    final value = await _edit(
      title: 'AP 이름 등록',
      message:
          'BSSID= 뒤에 AP이름을, 바로 윗줄에 # 5GHz ch36 형식으로 대역·채널을 적습니다. '
          '한 AP(Agent)의 2.4/5/6GHz BSSID에는 똑같은 이름을 쓰세요. 안드로이드 앱의 같은 화면에 있는 '
          '내용을 그대로 붙여 넣어도 됩니다. 이후 발생하는 이벤트부터 적용됩니다.',
      text: lines.join('\n'),
      hint: '# 5GHz ch36\naa:bb:cc:00:00:01=Agent1',
      lines: 10,
    );
    if (value == null) return;
    _settings.apText = value;
    final aps = _settings.aps.values;
    final names = {for (final ap in aps) ap.name}..remove('');
    final missing = aps.where((ap) => ap.frequency == 0).length;
    _toast(
      'AP ${names.length}대, BSSID ${aps.length}개를 등록했습니다.'
      '${missing == 0 ? '' : ' 대역·채널이 없는 BSSID가 $missing개 있습니다.'}',
    );
    setState(() {});
  }

  Future<void> _editMac() async {
    final value = await _edit(
      title: '단말 MAC 직접 입력',
      message:
          "설정 > Wi-Fi > 현재 네트워크의 ⓘ에 나오는 'Wi-Fi 주소'를 적습니다. 로그에 '수동입력'으로 "
          '표시되며, 비워 두면 해제됩니다.',
      text: _settings.mac,
      hint: '예: 00:11:22:33:44:55',
    );
    if (value == null) return;
    final mac = normalizeMac(value);
    if (mac.isEmpty && value.trim().isNotEmpty) {
      _toast('MAC 형식이 올바르지 않아 저장하지 않았습니다.');
      return;
    }
    setState(() => _settings.mac = mac);
  }

  Future<void> _editStream() async {
    final value = await _edit(
      title: '영상 주소 변경',
      message:
          'RTSP나 UDP 주소를 적습니다. 비워 두면 기본 주소를 씁니다.\n'
          'UDP는 udp://@:5000처럼 이 기기가 받을 포트를 적습니다.',
      text: _settings.streamUrl,
      hint: defaultStreamUrl,
    );
    if (value == null) return;
    final url = value.trim().isEmpty ? defaultStreamUrl : value.trim();
    if (!isStreamUrl(url)) {
      _toast('rtsp://주소 또는 udp://@:포트 형식이 아니어서 저장하지 않았습니다.');
      return;
    }
    _settings.streamUrl = url;
    if (_settings.showVideo) _applyVideo();
  }

  Future<void> _clearLog() async {
    final ok = await _confirm(
      title: '로그 삭제',
      message: '저장된 이벤트 로그를 모두 삭제할까요? 되돌릴 수 없습니다.',
      action: '삭제',
    );
    if (ok) setState(_monitor.log.clear);
  }

  // ---- CSV ----

  void _export() {
    final stamp = DateTime.now().toIso8601String().substring(0, 19);
    final name = 'wifi_roaming_${stamp.replaceAll(RegExp('[-:]'), '').replaceAll('T', '_')}.csv';
    try {
      _monitor.log.exportCsv(File('${widget.documents}/$name'), widget.model, widget.system);
    } on FileSystemException catch (e) {
      _toast('저장 실패: ${e.message}');
      return;
    }
    _settings.lastCsv = name;
    _toast("$name로 저장했습니다. '공유'에서 보낼 수 있습니다.");
  }

  Future<void> _share() async {
    final file = File('${widget.documents}/${_settings.lastCsv}');
    if (_settings.lastCsv.isEmpty || !file.existsSync()) {
      _toast("저장된 CSV가 없습니다. 먼저 'CSV 저장'을 눌러 주세요.");
      return;
    }
    await Native.share(file.path);
  }

  // ---- 창 ----

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String action,
    String cancel = '취소',
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(cancel)),
            TextButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  /// 취소하면 null.
  Future<String?> _edit({
    required String title,
    required String message,
    required String text,
    required String hint,
    int lines = 1,
  }) => showDialog<String>(
    context: context,
    builder: (_) => _EditDialog(title: title, message: message, text: text, hint: hint, lines: lines),
  );

  // ---- 화면 ----

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _monitor,
    builder: (context, _) {
      final video = _settings.showVideo
          ? VideoPane(
              controller: _video,
              fullscreen: _fullscreen,
              onFullscreen: () => _setFullscreen(!_fullscreen),
              onEdit: _editStream,
            )
          : null;
      final full = _fullscreen && video != null;
      return Stack(
        children: [
          Scaffold(
            appBar: full ? null : _appBar(),
            backgroundColor: full ? Colors.black : null,
            body: SafeArea(
              child: Column(
                children: [
                  if (video != null) Expanded(child: video),
                  if (!full) Expanded(flex: 4, child: _panel()), // 영상 1 : 측정 화면 4
                ],
              ),
            ),
          ),
          if (_monitor.popup case final record?)
            _Popup(record: record, onClose: _monitor.closePopup),
        ],
      );
    },
  );

  AppBar _appBar() => AppBar(
    title: const Text('Wi-Fi 로밍 모니터'),
    actions: [
      PopupMenuButton<_Menu>(
        onSelected: _onMenu,
        itemBuilder: (_) => [
          for (final item in _Menu.values)
            item == _Menu.video
                ? CheckedPopupMenuItem(
                    value: item,
                    checked: _settings.showVideo,
                    child: Text(item.label),
                  )
                : PopupMenuItem(value: item, child: Text(item.label)),
        ],
      ),
    ],
  );

  Widget _panel() {
    final records = _monitor.log.records;
    final running = _monitor.running;
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: records.length + 1,
            itemBuilder: (_, i) =>
                i == 0 ? _header() : _EventTile(record: records[records.length - i]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _toggle,
                  style: FilledButton.styleFrom(backgroundColor: running ? _bad : _primary),
                  child: Text(running ? '측정 중지' : '측정 시작'),
                ),
              ),
              OutlinedButton(onPressed: _export, child: const Text('CSV 저장')),
              OutlinedButton(onPressed: _share, child: const Text('공유')),
            ],
          ),
        ),
      ],
    );
  }

  Widget _header() {
    final warnings = _warnings();
    final records = _monitor.log.records;
    final counts = countVerdicts(records);
    // 검증 대상이 아닌 판정은 발생했을 때만 보여 준다.
    final others = [
      for (final v in const [Verdict.sameBandSwitch, Verdict.sameApUnknownBand, Verdict.unknown])
        if (counts[v]!.kept + counts[v]!.lost > 0)
          '${v.label}: ${counts[v]!.kept + counts[v]!.lost}회',
    ];
    const caption = TextStyle(color: _textSub, fontWeight: FontWeight.bold);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (warnings.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFDECEA),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              warnings.map((w) => '• $w').join('\n'),
              style: const TextStyle(color: _bad),
            ),
          ),
        _Card(child: _link()),
        Text(_monitor.running ? '이번 측정' : '지난 측정', style: caption),
        Row(
          spacing: 8,
          children: [
            Expanded(child: _tile(Verdict.roaming, _primary, counts)),
            Expanded(child: _tile(Verdict.bandSteering, _steering, counts)),
          ],
        ),
        if (others.isNotEmpty) Text(others.join('\n'), style: const TextStyle(color: _fair)),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            records.isEmpty ? '아직 기록된 이벤트가 없습니다.' : '이벤트 ${records.length}건 (최신순)',
            style: caption,
          ),
        ),
      ],
    );
  }

  Widget _tile(Verdict verdict, Color color, Map<Verdict, ({int kept, int lost})> counts) {
    final n = counts[verdict]!;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(verdict.label, style: const TextStyle(color: _textSub, fontWeight: FontWeight.bold)),
          Text(
            '${n.kept + n.lost}회',
            style: TextStyle(color: color, fontSize: 28, fontWeight: FontWeight.bold),
          ),
          Text(
            '끊김 없음 ${n.kept}\n끊김 후 재연결 ${n.lost}',
            style: const TextStyle(color: _textSub, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _link() {
    final running = _monitor.running;
    final s = _monitor.current;
    final name = _settings.aps[s?.bssid]?.name ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (!running)
              const _Chip('측정 중지됨', _inactive)
            else if (s == null)
              const _Chip('연결 없음', _bad)
            else ...[
              const _Chip('연결됨', _good),
              if (s.identified) ...[
                s.frequency == 0
                    ? const _Chip('대역 미등록', _fair)
                    : _Chip(bandOf(s.frequency), _primary),
                name.isEmpty ? const _Chip('AP 이름 미등록', _fair) : _Chip(name, _primaryDark),
              ],
            ],
          ],
        ),
        if (s == null)
          Text(running ? 'Wi-Fi 연결 없음 (또는 정보 확인 중)' : "'측정 시작'을 눌러 주세요.")
        else if (!s.identified)
          const Text('SSID/BSSID를 읽을 수 없어 끊김과 재연결만 기록합니다.')
        else ...[
          Text(s.ssid, style: const TextStyle(fontSize: 18)),
          Text(s.bssid, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          Text(
            '채널  ${s.frequency == 0 ? '미등록' : '${describeChannel(s.frequency)}, 등록한 값'}\n'
            '단말 MAC  ${s.mac.isEmpty ? '-' : '${s.mac} (수동입력)'}\n'
            'IP  ${s.ip.isEmpty ? '-' : s.ip}'
            '${s.security.isEmpty ? '' : '\n보안  ${s.security}'}',
            style: const TextStyle(color: _textSub),
          ),
        ],
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _outline),
      borderRadius: BorderRadius.circular(14),
    ),
    child: child,
  );
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
    ),
  );
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.record});

  final LogRecord record;

  @override
  Widget build(BuildContext context) {
    final r = record, s = record.info, color = Color(record.type.color);
    final name = r.apName.isEmpty ? '' : ' [${r.apName}]';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(left: BorderSide(color: color, width: 5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            r.type.label,
            style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.bold),
          ),
          Text(r.timeText, style: const TextStyle(color: _textSub, fontSize: 12)),
          if (s != null && s.identified) ...[
            Text('SSID: ${s.ssid}'),
            Text(
              'BSSID: ${s.bssid}$name',
              style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
            ),
            Text(
              '단말 MAC: ${s.mac.isEmpty ? '- (미확인)' : '${s.mac} (수동입력)'}\n'
              '채널: ${describeChannel(s.frequency)}${s.frequency == 0 ? '' : ' (등록값)'}\n'
              'IP: ${s.ip.isEmpty ? '-' : s.ip}',
            ),
          ],
          if (r.detail.isNotEmpty) Text('▶ ${r.detail}'),
        ],
      ),
    );
  }
}

/// 끊김과 SSID 변경을 알린다. X를 눌러야 닫히고, 바깥 화면은 그대로 조작할 수 있다.
class _Popup extends StatelessWidget {
  const _Popup({required this.record, required this.onClose});

  final LogRecord record;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final (title, body) = popupText(record);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Material(
          elevation: 12,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: _bad, width: 3),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 8, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          color: _bad,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: onClose,
                      icon: const Icon(Icons.close, semanticLabel: '닫기'),
                    ),
                  ],
                ),
                Text(body, style: const TextStyle(color: _text, fontSize: 16)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditDialog extends StatefulWidget {
  const _EditDialog({
    required this.title,
    required this.message,
    required this.text,
    required this.hint,
    required this.lines,
  });

  final String title;
  final String message;
  final String text;
  final String hint;
  final int lines;

  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final _controller = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        Text(widget.message),
        TextField(
          controller: _controller,
          minLines: widget.lines == 1 ? 1 : 4,
          maxLines: widget.lines,
          autocorrect: false,
          enableSuggestions: false,
          // iOS가 따옴표와 줄표를 다른 문자로 바꾸지 않게 한다.
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          decoration: InputDecoration(
            hintText: widget.hint,
            hintMaxLines: 2,
            border: const OutlineInputBorder(),
          ),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
      TextButton(
        onPressed: () => Navigator.pop(context, _controller.text),
        child: const Text('저장'),
      ),
    ],
  );
}
