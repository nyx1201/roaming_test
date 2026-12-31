/// iOS 기능 호출. ios/Runner/AppDelegate.swift의 NativeBridge와 짝을 이룬다.
library;

import 'package:flutter/services.dart';

const _methods = MethodChannel('wifi_roaming');
const _events = EventChannel('wifi_roaming/events');

abstract final class Native {
  static final Stream<Map<Object?, Object?>> events = _events
      .receiveBroadcastStream()
      .map((e) => e as Map<Object?, Object?>);

  /// model, system, private(로그·설정 폴더), documents(CSV 폴더)
  static Future<Map<String, String>> info() async =>
      (await _methods.invokeMapMethod<String, String>('info'))!;

  /// precise, approximate, denied, undecided, off
  static Future<String> locationStatus() async =>
      (await _methods.invokeMethod<String>('locationStatus'))!;

  static Future<void> requestLocation() => _methods.invokeMethod('requestLocation');
  static Future<void> requestNotification() => _methods.invokeMethod('requestNotification');
  static Future<void> openSettings() => _methods.invokeMethod('openSettings');
  static Future<void> start() => _methods.invokeMethod('start');
  static Future<void> stop() => _methods.invokeMethod('stop');

  static Future<void> notify(String title, String body) =>
      _methods.invokeMethod('notify', {'title': title, 'body': body});

  static Future<void> share(String path) => _methods.invokeMethod('share', {'path': path});

  /// 영상을 그릴 텍스처 번호를 돌려준다.
  static Future<int> videoPlay(String url, {required bool tcp, required int serial}) async =>
      (await _methods.invokeMethod<int>('videoPlay', {'url': url, 'tcp': tcp, 'serial': serial}))!;

  static Future<void> videoStop() => _methods.invokeMethod('videoStop');
}
