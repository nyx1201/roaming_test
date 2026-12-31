import CoreLocation
import Network
import NetworkExtension

/// 현재 Wi-Fi의 SSID·BSSID와 데이터 경로를 관찰해 Dart로 보낸다. 네트워크 설정은 바꾸지 않는다.
///
/// iOS는 BSSID가 바뀐 것을 일반 앱에 알려 주지 않으므로 주기적으로 조회한다. 끊김은 NWPathMonitor가
/// 알려 준다. 메인 스레드에서만 사용한다.
final class WifiMonitor: NSObject, CLLocationManagerDelegate {
  private static let pollSeconds = 0.25
  private static let queryTimeoutMs: Int64 = 3000

  private let send: ([String: Any]) -> Void
  private let location = CLLocationManager()
  private var wifiPaths: NWPathMonitor?
  private var defaultPaths: NWPathMonitor?
  private var timer: Timer?
  private var wifiPath: Network.NWPath?
  private var queryStartedAt: Int64?
  private var run = 0  // 중지하기 전에 보낸 조회의 응답을 가려낸다

  init(send: @escaping ([String: Any]) -> Void) {
    self.send = send
    super.init()
    location.delegate = self
  }

  func start() {
    stop()
    // 위치 갱신을 받는 동안에는 다른 앱을 보거나 화면이 꺼져도 iOS가 앱을 멈추지 않는다.
    location.desiredAccuracy = kCLLocationAccuracyHundredMeters
    location.distanceFilter = kCLDistanceFilterNone
    location.pausesLocationUpdatesAutomatically = false
    location.allowsBackgroundLocationUpdates = true
    location.showsBackgroundLocationIndicator = true
    location.startUpdatingLocation()

    let wifi = NWPathMonitor(requiredInterfaceType: .wifi)
    wifi.pathUpdateHandler = { [weak self] path in
      guard let self else { return }
      self.wifiPath = path
      if path.status == .satisfied {
        self.query()
      } else {
        self.report(nil)
      }
    }
    wifi.start(queue: .main)
    wifiPaths = wifi

    let route = NWPathMonitor()
    route.pathUpdateHandler = { [weak self] path in
      // 경로가 잠시 없어지는 것은 끊김으로 알 수 있으므로 무시한다.
      guard path.status == .satisfied else { return }
      self?.send(["type": "path", "name": Self.name(of: path), "wall": Clock.wall()])
    }
    route.start(queue: .main)
    defaultPaths = route

    let timer = Timer(timeInterval: Self.pollSeconds, repeats: true) { [weak self] _ in
      self?.query()
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  func stop() {
    run += 1
    timer?.invalidate()
    timer = nil
    wifiPaths?.cancel()
    wifiPaths = nil
    defaultPaths?.cancel()
    defaultPaths = nil
    wifiPath = nil
    queryStartedAt = nil
    location.stopUpdatingLocation()
  }

  private var wifiUp: Bool { wifiPath?.status == .satisfied }

  private func query() {
    let now = Clock.elapsed()
    if let started = queryStartedAt, now - started < Self.queryTimeoutMs { return }
    guard wifiUp else { return }
    queryStartedAt = now
    let run = self.run
    NEHotspotNetwork.fetchCurrent { [weak self] network in
      DispatchQueue.main.async {
        guard let self, run == self.run else { return }
        self.queryStartedAt = nil
        // 조회하는 사이에 끊겼으면 옛 정보이므로 버린다.
        if self.wifiUp { self.report(network) }
      }
    }
  }

  private func report(_ network: NEHotspotNetwork?) {
    var event: [String: Any] = [
      "type": "link", "wifi": wifiUp, "wall": Clock.wall(), "elapsed": Clock.elapsed(),
    ]
    if let network {
      event["ssid"] = network.ssid
      event["bssid"] = network.bssid
      event["security"] = Self.name(of: network.securityType)
      event["ip"] = Self.wifiAddress()
      event["gateway"] = gateway()
    }
    send(event)
  }

  private static func name(of path: Network.NWPath) -> String {
    if path.usesInterfaceType(.wifi) { return "Wi-Fi" }
    if path.usesInterfaceType(.cellular) { return "모바일 데이터" }
    if path.usesInterfaceType(.wiredEthernet) { return "유선 LAN" }
    return "기타 네트워크"
  }

  private static func name(of security: NEHotspotNetworkSecurityType) -> String {
    switch security {
    case .open: return "Open"
    case .WEP: return "WEP"
    case .personal: return "WPA/WPA2/WPA3-Personal"
    case .enterprise: return "WPA/WPA2/WPA3-Enterprise"
    default: return ""
    }
  }

  private func gateway() -> String {
    for case .hostPort(let host, _) in wifiPath?.gateways ?? [] {
      if case .ipv4 = host { return String("\(host)".prefix { $0 != "%" }) }
    }
    return ""
  }

  /// Wi-Fi(en0)의 IPv4 주소. 없으면 "".
  private static func wifiAddress() -> String {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return "" }
    defer { freeifaddrs(list) }
    var next = list
    while let item = next?.pointee {
      next = item.ifa_next
      guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
        String(cString: item.ifa_name) == "en0"
      else { continue }
      var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      if getnameinfo(
        address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0,
        NI_NUMERICHOST) == 0
      {
        return String(cString: text)
      }
    }
    return ""
  }

  // MARK: - 위치 권한. BSSID를 읽으려면 '정확한 위치'가 필요하다.

  func requestLocation() { location.requestWhenInUseAuthorization() }

  /// "precise", "approximate", "denied", "undecided", "off"(아이폰의 위치 서비스가 꺼짐)
  func locationStatus(_ done: @escaping (String) -> Void) {
    // 이 조회는 오래 걸릴 수 있어 메인 스레드에서 부르지 말라고 Apple이 안내한다.
    DispatchQueue.global().async {
      let enabled = CLLocationManager.locationServicesEnabled()
      DispatchQueue.main.async { done(enabled ? self.permission : "off") }
    }
  }

  private var permission: String {
    switch location.authorizationStatus {
    case .notDetermined: return "undecided"
    case .authorizedWhenInUse, .authorizedAlways:
      return location.accuracyAuthorization == .fullAccuracy ? "precise" : "approximate"
    default: return "denied"
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    send(["type": "location"])
  }

  /// 앱이 멈추지 않게 하려고 받을 뿐, 위치 값은 읽거나 저장하지 않는다.
  func locationManager(_ manager: CLLocationManager, didUpdateLocations: [CLLocation]) {}

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    NSLog("위치 갱신 실패: %@", error.localizedDescription)
  }
}
