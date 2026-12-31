// swift-tools-version: 5.9
import PackageDescription

// MobileVLCKit.xcframework는 용량이 커서 저장소에 넣지 않는다. tool/fetch_vlc.sh가 내려받는다.
let package = Package(
  name: "VlcKit",
  platforms: [.iOS(.v15)],
  products: [.library(name: "VlcKit", targets: ["LibVlc"])],
  targets: [
    .binaryTarget(name: "MobileVLCKit", path: "MobileVLCKit.xcframework"),
    .target(
      name: "LibVlc",
      dependencies: ["MobileVLCKit"],
      // MobileVLCKit 3.7.5 podspec에 적힌 목록과 같다.
      linkerSettings: [
        .linkedFramework("QuartzCore"), .linkedFramework("CoreText"),
        .linkedFramework("AVFoundation"), .linkedFramework("Security"),
        .linkedFramework("CFNetwork"), .linkedFramework("AudioToolbox"),
        .linkedFramework("OpenGLES"), .linkedFramework("CoreGraphics"),
        .linkedFramework("VideoToolbox"), .linkedFramework("CoreMedia"),
        .linkedLibrary("c++"), .linkedLibrary("xml2"), .linkedLibrary("z"),
        .linkedLibrary("bz2"), .linkedLibrary("iconv"),
      ]),
  ]
)
