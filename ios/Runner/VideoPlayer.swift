import CoreVideo
import Flutter
import LibVlc

/// RTSP·UDP 영상을 libVLC로 재생하고, 프레임을 Flutter 텍스처로 넘기면서 보여 준 시각을 잰다.
///
/// 언제 다시 접속할지는 Dart의 VideoController가 정한다.
final class VideoPlayer {
  private static let bufferMs = 500  // 리눅스 앱과 같은 값
  private static let vlc: OpaquePointer? = vlc_create()

  private let frames = FrameTexture()
  private let textures: FlutterTextureRegistry
  private let send: ([String: Any]) -> Void
  let textureId: Int64

  // 서버 응답을 기다리며 몇 초 걸릴 수 있어, 접속과 종료는 이 큐에서 순서대로 한다.
  private let worker = DispatchQueue(label: "video")
  private var player: OpaquePointer?
  private var watch: DispatchSourceTimer?
  private var checks = 0

  init(textures: FlutterTextureRegistry, send: @escaping ([String: Any]) -> Void) {
    self.textures = textures
    self.send = send
    textureId = textures.register(frames)
  }

  /// 재생 중이면 끊고 새로 접속한다. serial은 이 접속에서 보내는 이벤트에 붙는다.
  func play(url: String, tcp: Bool, serial: Int) {
    worker.async { self.open(url: url, tcp: tcp, serial: serial) }
  }

  func stop() {
    worker.async { self.close() }
  }

  private func open(url: String, tcp: Bool, serial: Int) {
    close()
    vlc_clear_log()
    vlc_set_address(WifiMonitor.wifiAddress())
    guard let vlc = Self.vlc, let media = libvlc_media_new_location(vlc, url) else {
      return fail(serial)
    }
    libvlc_media_add_option(media, ":network-caching=\(Self.bufferMs)")
    // 데이터가 한 번 늦으면 VLC가 버퍼를 늘려 다음 멈춤이 가려지므로 막는다.
    libvlc_media_add_option(media, ":clock-jitter=0")
    if tcp { libvlc_media_add_option(media, ":rtsp-tcp") }
    let created = libvlc_media_player_new_from_media(media)
    libvlc_media_release(media)
    guard let player = created else { return fail(serial) }
    self.player = player

    frames.onFrame = { [weak self] elapsed, width, height in
      DispatchQueue.main.async {
        guard let self else { return }
        self.textures.textureFrameAvailable(self.textureId)
        self.send([
          "type": "frame", "serial": serial, "elapsed": elapsed, "width": width, "height": height,
        ])
      }
    }
    // frames는 이 객체가 갖고 있고, close()가 끝나면 VLC가 더는 부르지 않는다.
    libvlc_video_set_callbacks(
      player,
      { opaque, planes in
        FrameTexture.from(opaque).lockFrame(planes!)
        return nil
      },
      { opaque, _, _ in FrameTexture.from(opaque).unlockFrame() },
      { opaque, _ in FrameTexture.from(opaque).displayFrame() },
      Unmanaged.passUnretained(frames).toOpaque())
    libvlc_video_set_format_callbacks(
      player,
      { opaque, chroma, width, height, pitches, lines in
        memcpy(chroma!, "NV12", 4)
        return FrameTexture.from(opaque!.pointee).setUp(
          width: Int(width!.pointee), height: Int(height!.pointee), pitches: pitches!,
          lines: lines!)
      }, nil)
    if libvlc_media_player_play(player) != 0 { return fail(serial) }

    let watch = DispatchSource.makeTimerSource(queue: worker)
    watch.schedule(deadline: .now() + 0.25, repeating: 0.25)
    watch.setEventHandler { [weak self] in
      guard let self, let player = self.player else { return }
      guard vlc_has_failed(player) != 0 else {
        self.checks += 1
        if self.checks % 4 == 0 { self.report(serial) }  // 1초마다
        return
      }
      self.watch?.cancel()
      self.watch = nil
      self.fail(serial)
    }
    watch.resume()
    self.watch = watch
  }

  private func close() {
    watch?.cancel()
    watch = nil
    guard let player else { return }
    libvlc_media_player_stop(player)
    libvlc_media_player_release(player)
    self.player = nil
  }

  /// 영상이 나오지 않는 이유를 화면에서 알 수 있게 VLC의 진행 상태와 오류를 보낸다.
  private func report(_ serial: Int) {
    var text = [CChar](repeating: 0, count: 2048)
    vlc_describe(player, &text, text.count)
    let info = String(cString: text)
    DispatchQueue.main.async {
      self.send(["type": "videoInfo", "serial": serial, "text": info])
    }
  }

  private func fail(_ serial: Int) {
    report(serial)
    DispatchQueue.main.async { self.send(["type": "videoFailed", "serial": serial]) }
  }
}

/// VLC가 프레임을 써 넣고 Flutter가 읽어 가는 텍스처.
private final class FrameTexture: NSObject, FlutterTexture {
  /// 프레임을 보여 줄 때 VLC 스레드에서 불린다. (시각, 너비, 높이)
  var onFrame: ((Int64, Int, Int) -> Void)?

  private var pool: CVPixelBufferPool?
  private var spare: CVPixelBuffer?  // 새 버퍼를 만들지 못했을 때 쓴다
  private var pending: CVPixelBuffer?  // VLC가 쓰는 중이거나 다 써서 표시를 기다리는 프레임
  private var width = 0
  private var height = 0

  private let mutex = NSLock()
  private var latest: CVPixelBuffer?  // mutex로 보호한다

  static func from(_ opaque: UnsafeMutableRawPointer?) -> FrameTexture {
    Unmanaged<FrameTexture>.fromOpaque(opaque!).takeUnretainedValue()
  }

  /// 0을 돌려주면 VLC가 영상 출력을 포기한다.
  func setUp(
    width: Int, height: Int, pitches: UnsafeMutablePointer<UInt32>,
    lines: UnsafeMutablePointer<UInt32>
  ) -> UInt32 {
    let attributes: [CFString: Any] = [
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelBufferWidthKey: width,
      kCVPixelBufferHeightKey: height,
      kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
      kCVPixelBufferMetalCompatibilityKey: true,
    ]
    pool = nil
    CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
    guard let first = makeBuffer() else { return 0 }
    spare = first
    self.width = width
    self.height = height
    for plane in 0..<2 {
      pitches[plane] = UInt32(CVPixelBufferGetBytesPerRowOfPlane(first, plane))
      lines[plane] = UInt32(CVPixelBufferGetHeightOfPlane(first, plane))
    }
    return 1
  }

  private func makeBuffer() -> CVPixelBuffer? {
    guard let pool else { return nil }
    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
    return buffer
  }

  func lockFrame(_ planes: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
    let buffer = makeBuffer() ?? spare!
    pending = buffer
    CVPixelBufferLockBaseAddress(buffer, [])
    planes[0] = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)
    planes[1] = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)
  }

  func unlockFrame() {
    if let pending { CVPixelBufferUnlockBaseAddress(pending, []) }
  }

  func displayFrame() {
    let now = Clock.elapsed()
    mutex.lock()
    latest = pending
    mutex.unlock()
    pending = nil
    onFrame?(now, width, height)
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    mutex.lock()
    defer { mutex.unlock() }
    return latest.map { Unmanaged.passRetained($0) }
  }
}
