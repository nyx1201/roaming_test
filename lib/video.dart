import 'dart:async';

import 'package:flutter/material.dart';

import 'core.dart';
import 'native.dart';

/// 실시간 영상의 접속 상태를 지켜보고, 끊기거나 멈추면 다시 접속한다.
class VideoController extends ChangeNotifier {
  VideoController({required this.onFreeze}) {
    _events = Native.events.listen(_onEvent);
  }

  static const _check = Duration(milliseconds: 250);
  static const _retryAfter = Duration(seconds: 3);
  static const _connectTimeout = Duration(seconds: 15);
  static const _stall = Duration(seconds: 5);

  /// 멈춰 있던 시간(ms), 설명. 이 시점에 멈춤이 끝났다.
  final void Function(int frozenMs, String detail) onFreeze;

  late final StreamSubscription<Map<Object?, Object?>> _events;
  final _meter = FreezeMeter();
  final _sinceProgress = Stopwatch(); // 접속을 시작했거나 마지막 프레임을 받은 뒤 지난 시간
  final _sinceFrame = Stopwatch(); // 다시 접속하는 동안에도 멈춘 시간을 재기 위해 따로 둔다
  final _sinceStart = Stopwatch(); // 이번 접속에서 첫 프레임을 받은 뒤 지난 시간
  final _sinceFailure = Stopwatch(); // 돌고 있으면 다시 접속하기를 기다리는 중
  Timer? _timer;
  String _url = '';
  int _serial = 0; // 지금 유효한 접속 번호
  int _lastFrame = 0;
  // 영상을 못 받으면 번갈아 시도한다. TCP를 먼저 요청하면 서버가 거절해 UDP로 받을 때도 VLC가 연결 유지
  // 신호를 보내지 않아, 시연 서버(VLC 3.0.20)가 60초마다 영상을 끊는다.
  bool _tcp = false;
  bool _showing = false; // 이번 접속에서 영상이 나온 적이 있는지
  bool _reconnected = false; // 마지막 프레임 이후 다시 접속했는지

  int? textureId;
  Size size = const Size(1920, 1080);
  String message = ''; // 영상 위에 띄울 안내
  String info = ''; // VLC의 진행 상태와 오류. 안내가 있을 때만 함께 보여 준다
  String lastDrop = ''; // 나오던 영상이 마지막으로 끊긴 이유. 다시 나올 때까지 보여 준다

  /// 재생 중이면 끊고 주어진 주소로 다시 접속한다.
  void start(String url) {
    endFreeze();
    _timer ??= Timer.periodic(_check, (_) => _onCheck());
    _connect(url);
  }

  /// 재생을 멈추고 서버 접속을 끊는다.
  void stop() {
    if (_timer == null) return;
    endFreeze();
    _timer!.cancel();
    _timer = null;
    _serial++;
    unawaited(Native.videoStop());
    _show('');
  }

  /// 진행 중인 멈춤이 있으면 지금까지의 시간을 알리고, 다음 프레임부터 새로 잰다.
  void endFreeze() {
    final frozen = _meter.end(_lastFrame + _sinceFrame.elapsedMilliseconds);
    if (frozen >= 0) {
      onFreeze(frozen, '${_meter.describe(frozen)}, 영상이 돌아오기 전에 측정이 끝남');
    }
    _reconnected = false;
    lastDrop = '';
  }

  @override
  void dispose() {
    stop();
    _events.cancel();
    super.dispose();
  }

  Future<void> _connect(String url) async {
    _url = url;
    _showing = false;
    _sinceFailure
      ..stop()
      ..reset();
    _sinceProgress
      ..reset()
      ..start();
    final serial = ++_serial;
    info = '';
    _show('영상 접속 중\n$url');
    final id = await Native.videoPlay(url, tcp: _tcp, serial: serial);
    if (textureId != id) {
      textureId = id;
      notifyListeners();
    }
  }

  void _onEvent(Map<Object?, Object?> e) {
    if (e['serial'] != _serial || _timer == null) return;
    switch (e['type']) {
      case 'frame':
        _onFrame(e['elapsed'] as int, e['width'] as int, e['height'] as int);
      case 'videoInfo':
        info = e['text'] as String;
        if (message.isNotEmpty) notifyListeners();
      case 'videoFailed':
        _retry('영상 연결 끊김');
    }
  }

  void _onFrame(int now, int width, int height) {
    _lastFrame = now;
    _sinceFrame
      ..reset()
      ..start();
    _sinceProgress.reset();
    if (!_showing) {
      _sinceStart
        ..reset()
        ..start();
    }
    _showing = true;
    _sinceFailure
      ..stop()
      ..reset();
    final newSize = Size(width.toDouble(), height.toDouble());
    if (newSize != size) {
      size = newSize;
      notifyListeners();
    }
    _show('');
    final frozen = _meter.onFrame(now);
    if (frozen >= 0) {
      final how = _reconnected ? '영상을 다시 접속해 재개. $lastDrop' : '접속을 유지한 채 재개';
      onFreeze(frozen, '${_meter.describe(frozen)}, $how');
    }
    _reconnected = false;
    lastDrop = '';
  }

  void _onCheck() {
    if (_sinceFailure.isRunning) {
      if (_sinceFailure.elapsed >= _retryAfter) {
        _reconnected = true;
        _connect(_url);
      }
    } else if (!_showing && _sinceProgress.elapsed > _connectTimeout) {
      _retry('영상을 받지 못함');
    } else if (_showing && _sinceProgress.elapsed > _stall) {
      _retry('영상 멈춤');
    }
  }

  void _retry(String reason) {
    if (_sinceFailure.isRunning) return;
    if (_showing) {
      final vlc = info.replaceAll('\n', ' / ');
      lastDrop = '끊긴 이유: ${_sinceStart.elapsed.inSeconds}초 재생 후 $reason ($vlc)';
    } else {
      _tcp = !_tcp;
    }
    _sinceFailure.start();
    _show('$reason, 다시 접속합니다.\n$_url');
  }

  void _show(String text) {
    if (message == text) return;
    message = text;
    notifyListeners();
  }
}

class VideoPane extends StatelessWidget {
  const VideoPane({
    super.key,
    required this.controller,
    required this.fullscreen,
    required this.onFullscreen,
    required this.onEdit,
  });

  final VideoController controller;
  final bool fullscreen;
  final VoidCallback onFullscreen;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          if (controller.textureId case final id?) _picture(id, controller.size),
          if (controller.message.isNotEmpty)
            Center(
              child: SingleChildScrollView(
                child: Text.rich(
                  TextSpan(
                    text: controller.message,
                    children: [
                      for (final text in [controller.info, controller.lastDrop])
                        if (text.isNotEmpty)
                          TextSpan(text: '\n$text', style: const TextStyle(fontSize: 11)),
                    ],
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    shadows: [Shadow(blurRadius: 4), Shadow(blurRadius: 4)],
                  ),
                ),
              ),
            ),
          Positioned(
            right: 4,
            bottom: 0,
            child: Row(
              children: [
                IconButton(
                  onPressed: onEdit,
                  tooltip: '영상 주소 변경',
                  icon: const Icon(Icons.edit, color: Colors.white),
                ),
                IconButton(
                  onPressed: onFullscreen,
                  tooltip: fullscreen ? '전체 화면 끝내기' : '전체 화면',
                  icon: Icon(
                    fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _picture(int id, Size size) {
    // 1080p 영상은 부호화 단위 때문에 1088줄로 올 수 있다. 아래 8줄은 영상이 아니다.
    final visible = size.height == 1088 ? 1080.0 : size.height;
    return FittedBox(
      child: ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: visible / size.height,
          child: SizedBox.fromSize(size: size, child: Texture(textureId: id)),
        ),
      ),
    );
  }
}
