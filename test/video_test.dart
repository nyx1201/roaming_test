// 영상이 나오지 않을 때만 VLC의 상태와 오류를 보여 주는지 확인한다.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_roaming_monitor/video.dart';

void main() {
  testWidgets('VLC 오류는 영상이 나올 때까지만 보인다', (tester) async {
    late MockStreamHandlerEventSink sink;
    final serials = <int>[];
    final tcp = <bool>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('wifi_roaming'), (call) async {
      if (call.method != 'videoPlay') return null;
      serials.add((call.arguments as Map)['serial'] as int);
      tcp.add((call.arguments as Map)['tcp'] as bool);
      return 1;
    });
    messenger.setMockStreamHandler(
      const EventChannel('wifi_roaming/events'),
      MockStreamHandler.inline(onListen: (_, events) {
        sink = events;
      }),
    );
    final freezes = <String>[];
    final controller = VideoController(onFreeze: (_, detail) => freezes.add(detail));
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 375,
            height: 120, // 작은 iPhone에서 영상이 차지하는 높이
            child: VideoPane(
              controller: controller,
              fullscreen: false,
              onFullscreen: () {},
              onEdit: () {},
            ),
          ),
        ),
      ),
    );
    controller.start('rtsp://test/live');
    await tester.pump();
    expect(tcp, [false]); // TCP를 먼저 요청하면 서버가 60초마다 끊는다

    Future<void> send(Map<String, Object> event, {int? serial}) async {
      sink.success({...event, 'serial': serial ?? serials.last});
      await tester.pump();
      await tester.pump();
    }

    final lines = [for (var i = 0; i < 6; i++) '[오류] live555: 접속 실패 $i'].join('\n');
    await send({'type': 'videoInfo', 'text': '지난 접속'}, serial: serials.last - 1);
    expect(find.textContaining('지난 접속'), findsNothing);
    await send({'type': 'videoInfo', 'text': lines});
    expect(find.textContaining('접속 실패 5'), findsOneWidget);
    await send({'type': 'videoFailed'});
    expect(find.textContaining('영상 연결 끊김'), findsOneWidget);
    expect(find.textContaining('접속 실패 5'), findsOneWidget);

    await send({'type': 'frame', 'elapsed': 1, 'width': 1920, 'height': 1080});
    await send({'type': 'videoInfo', 'text': lines});
    expect(find.textContaining('접속 실패'), findsNothing);

    // 나오던 영상이 끊기면, 다시 접속하는 동안과 멈춤 기록에 이유가 남는다.
    await send({'type': 'videoInfo', 'text': 'VLC 상태: 끝남\n받음 9KB'});
    await send({'type': 'videoFailed'});
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3100)));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.textContaining('영상 접속 중'), findsOneWidget);
    expect(find.textContaining('영상 연결 끊김 (VLC 상태: 끝남 / 받음 9KB)'), findsOneWidget);
    await send({'type': 'frame', 'elapsed': 5000, 'width': 1920, 'height': 1080});
    expect(freezes.single, contains('다시 접속해 재개. 끊긴 이유: '));
    expect(find.textContaining('끊긴 이유'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
