#!/bin/bash
# VideoLAN이 배포하는 MobileVLCKit을 내려받아 ios/VlcKit에 푼다.
# 주소와 SHA-256은 CocoaPods에 등록된 MobileVLCKit 3.7.5 podspec에 적힌 값이다.
set -euo pipefail

URL=https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.5-a213fd11-6de05adc.tar.xz
SHA256=a76f7a6cfcde4209b56f943e6e18400659d8a7a93ff482f8b1d059468d11e6be

cd "$(dirname "$0")/../ios/VlcKit"
if [ -d MobileVLCKit.xcframework ]; then
  echo "이미 있음: MobileVLCKit.xcframework"
  exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fL --retry 3 -o "$work/vlc.tar.xz" "$URL"
echo "$SHA256  $work/vlc.tar.xz" | shasum -a 256 -c -
tar -xf "$work/vlc.tar.xz" -C "$work"
mv "$(find "$work" -type d -name MobileVLCKit.xcframework | head -1)" .
echo "받음: MobileVLCKit.xcframework"
