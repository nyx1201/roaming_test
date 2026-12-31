#!/bin/bash
# GitHub Actions의 macOS 러너에서만 쓴다. Secrets의 인증서와 프로파일로 서명을 준비한다.
# Bundle ID와 팀 ID는 프로파일에서 읽으므로 소스에 적지 않아도 된다.
set -euo pipefail

fail() {
  echo "::error::$1"
  exit 1
}

for name in IOS_DIST_KEY_BASE64 IOS_DIST_CER_BASE64 IOS_PROFILE_BASE64 ASC_KEY_BASE64 ASC_KEY_ID \
  ASC_ISSUER_ID; do
  [ -n "${!name}" ] || fail "GitHub Secrets에 $name 값이 없습니다. iphone/README.md의 표를 확인하세요."
done

cd "$RUNNER_TEMP"
umask 077
printf %s "$IOS_DIST_KEY_BASE64" | base64 -D > dist.key
printf %s "$IOS_DIST_CER_BASE64" | base64 -D > dist.cer
printf %s "$IOS_PROFILE_BASE64" | base64 -D > app.mobileprovision

# App Store Connect에 올릴 때 altool이 찾는 위치
mkdir -p ~/.appstoreconnect/private_keys
printf %s "$ASC_KEY_BASE64" | base64 -D > ~/.appstoreconnect/private_keys/"AuthKey_$ASC_KEY_ID.p8"

# 프로파일 확인
security cms -D -i app.mobileprovision > profile.plist
read_profile() { /usr/libexec/PlistBuddy -c "Print :$1" profile.plist; }
team=$(read_profile TeamIdentifier:0)
uuid=$(read_profile UUID)
app_id=$(read_profile Entitlements:application-identifier)
bundle_id=${app_id#*.}
[ "$bundle_id" != "*" ] || fail "와일드카드 App ID의 프로파일입니다. 앱 전용 App ID로 다시 만드세요."
[ "$(read_profile Entitlements:com.apple.developer.networking.wifi-info 2>/dev/null)" = true ] ||
  fail "프로파일에 Access WiFi Information이 없습니다. App ID에서 켠 뒤 프로파일을 다시 만드세요."
for dir in ~/Library/MobileDevice/"Provisioning Profiles" \
  ~/Library/Developer/Xcode/UserData/"Provisioning Profiles"; do
  mkdir -p "$dir"
  cp app.mobileprovision "$dir/$uuid.mobileprovision"
done

# 인증서를 임시 키체인에 넣는다. 러너는 작업이 끝나면 통째로 폐기된다.
/usr/bin/openssl x509 -inform DER -in dist.cer -out dist.pem
[ "$(/usr/bin/openssl x509 -in dist.pem -noout -pubkey)" = \
  "$(/usr/bin/openssl rsa -in dist.key -pubout 2>/dev/null)" ] ||
  fail "인증서와 비밀 키가 서로 다른 짝입니다. ios_dist.key로 만든 CSR로 발급한 인증서인지 확인하세요."
password=$(uuidgen)
/usr/bin/openssl pkcs12 -export -inkey dist.key -in dist.pem -out dist.p12 -passout "pass:$password"
keychain="$RUNNER_TEMP/signing.keychain-db"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import dist.p12 -k "$keychain" -P "$password" -f pkcs12 -A
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" > /dev/null
security list-keychains -d user -s "$keychain" login.keychain-db
rm dist.key dist.p12

cat > ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>signingStyle</key><string>manual</string>
  <key>teamID</key><string>$team</string>
  <key>provisioningProfiles</key>
  <dict><key>$bundle_id</key><string>$uuid</string></dict>
</dict>
</plist>
PLIST

cd "$GITHUB_WORKSPACE/iphone/ios"
sed -i '' "s/com\.example\.wifiRoamingMonitor/$bundle_id/g" Runner.xcodeproj/project.pbxproj
cat > Flutter/Signing.xcconfig <<CONFIG
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY = Apple Distribution
CODE_SIGN_IDENTITY[sdk=iphoneos*] = Apple Distribution
DEVELOPMENT_TEAM = $team
PROVISIONING_PROFILE_SPECIFIER = $uuid
CONFIG
echo "서명 준비 완료: $bundle_id"
