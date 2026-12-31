import Foundation

enum Clock {
  /// epoch ms.
  static func wall() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

  /// 절전 시간까지 포함해 흐르는 시계(ms). 시각 변경의 영향을 받지 않는다.
  static func elapsed() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000) }
}
