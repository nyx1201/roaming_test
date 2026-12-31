# Wi-Fi 로밍 모니터 (iPhone)

안드로이드·리눅스 앱과 같은 규칙으로 AP(Agent) 간 로밍, 밴드 스티어링, 끊김, 영상 멈춤을 기록하는 iPhone 앱이다. Flutter로 만들었고, Mac 없이 Windows의 VS Code와 GitHub Actions로 빌드해 TestFlight로 설치한다.

> 상태: 소스만 작성했다. Flutter 테스트, iOS 컴파일, iPhone 실행은 아직 한 번도 하지 않았다. 첫 빌드에서 오류가 날 수 있다.

## 시작하기 전에 알아 둘 것

1. **유료 Apple Developer Program 가입이 반드시 필요하다.** SSID와 BSSID를 읽으려면 `Access WiFi information` 권한이 필요한데, [Apple 표](https://developer.apple.com/help/account/reference/supported-capabilities-ios)에 따르면 무료 계정에는 주지 않는다.
2. **iOS는 채널, 주파수, RSSI, 속도, 단말 MAC을 앱에 알려 주지 않는다.** 그래서 대역과 채널은 BSSID별로 미리 등록한 값을 쓴다. 등록하지 않으면 밴드 스티어링을 판정할 수 없다.

## 안드로이드 앱과 비교

| 항목 | iPhone |
|---|---|
| SSID, BSSID, 연결·끊김·재연결, AP 간 로밍 | 같다 |
| 대역, 채널, 주파수 | **등록한 값.** 측정값이 아니며 CSV의 `상세`에도 그렇게 적는다 |
| 밴드 스티어링 | 두 BSSID의 AP이름과 대역을 모두 등록했을 때 판정한다. 대역이 없으면 `동일 AP 내 전환 (대역 미등록)`으로 센다 |
| BSSID가 그대로인 채널 변경, Wi-Fi 7 MLO | **감지할 수 없다** |
| RSSI, 속도, 대역폭, Wi-Fi 규격 | **읽을 수 없다.** CSV에서 빈 칸 |
| 단말 MAC | 직접 입력한 값만 기록한다 |
| 전환 감지 | 0.25초마다 조회한다. 안드로이드처럼 OS가 바로 알려 주지 않으므로 시각이 그만큼 늦을 수 있다 |
| 끊김 팝업 | 앱 화면에서는 같다(X를 눌러야 닫힘). iOS는 다른 앱 위에 창을 띄울 수 없어, 다른 앱을 볼 때는 알림으로 대신한다 |
| 실시간 영상, 전체 화면, 영상 멈춤 기록 | 같다. 단, 버퍼는 500ms로 안드로이드 앱(1000ms)보다 짧다 |
| 데이터 경로 | Wi-Fi와 모바일 데이터 전환을 기록한다. 인터넷 확인 결과는 iOS가 주지 않아 적지 않는다 |
| CSV | 40개 열의 이름과 순서가 같아 합칠 수 있다. `Android버전` 열에는 iOS 버전이 들어간다 |
| 공유 | iOS 공유 창에서 카카오톡, 메일 등을 고른다. 저장한 파일은 '파일' 앱의 이 앱 폴더에도 있다 |

---

# 설치 가이드 (Windows + VS Code + GitHub Actions)

순서: 1 개발 도구 → 2 GitHub에 올리기 → 3 첫 빌드 → 4 Apple 서명 준비 → 5 GitHub에 등록 → 6 iPhone에 설치. **1~3단계는 Apple 유료 가입 없이도 할 수 있으므로**, 빌드가 되는지 먼저 확인한 뒤 가입하는 것이 좋다.

## 1. 개발 도구 설치

1. [Git for Windows](https://git-scm.com/download/win)와 [VS Code](https://code.visualstudio.com)를 설치한다.
2. VS Code 왼쪽의 확장(Extensions)에서 **Flutter**를 설치한다. Dart도 함께 설치된다.
3. `Ctrl+Shift+P` > **Flutter: New Project**를 고른다. SDK를 찾지 못한다는 창이 뜨면 **Download SDK**를 누르고 설치할 폴더(예: `C:\dev`)를 고른다. 끝나면 **Add SDK to PATH**를 누른다. 새 프로젝트는 만들지 않고 취소한다.
4. VS Code를 완전히 껐다 켜고, 메뉴 **파일 > 폴더 열기**로 `wifi-roaming-monitor`를 연다.
5. **터미널 > 새 터미널**에서 테스트를 실행한다.

```powershell
cd iphone
```

```powershell
flutter pub get
```

```powershell
flutter analyze --no-fatal-infos
```

```powershell
flutter test
```

마지막에 `All tests passed!`가 나오면 된다. `flutter doctor`가 Android나 Visual Studio에 대해 경고해도 이 앱과는 관계없다. Windows에서는 iPhone 앱을 빌드하거나 실행할 수 없으므로 빌드는 GitHub의 Mac이 한다.

## 2. GitHub에 올리기

1. [github.com](https://github.com)에 가입한다.
2. VS Code 왼쪽의 소스 제어(Source Control)에서 **GitHub에 게시(Publish to GitHub)**를 누르고 로그인한다.
3. **Private repository**를 고른다. 이 저장소에는 사내 영상 서버 주소가 들어 있다.
4. 기본 브랜치 이름이 `main`인지 확인한다. 다르면 push해도 자동 빌드가 돌지 않으므로 `.github/workflows/iphone.yml`의 `branches: [main]`을 맞춘다.

`.github` 폴더가 저장소의 맨 위에 있어야 한다. `iphone` 폴더만 따로 올리면 빌드가 시작되지 않는다.

**비용**: 비공개 저장소의 Mac 빌드는 1분에 0.062달러이고, 무료 계정에는 매달 12달러어치가 포함된다([GitHub 안내](https://docs.github.com/en/billing/concepts/product-billing/github-actions), 2026년 12월 확인). 계산하면 한 달에 약 190분이다. 공개 저장소는 무료이다.

## 3. 첫 빌드 확인

1. 저장소 웹 페이지의 **Actions** 탭을 연다. 올리자마자 `iPhone` 작업이 시작돼 있다. 없으면 왼쪽에서 **iPhone** > **Run workflow**를 누른다(`서명해서 TestFlight에 올리기`는 끈 채로).
2. `test`와 `build`가 모두 초록색이면 성공이다. 이 단계의 결과물은 서명이 없어 iPhone에 설치할 수 없다.
3. 빨간색이면 실패한 단계를 눌러 나온 오류를 복사해 둔다.

## 4. Apple 서명 준비

### 4-1. 가입

[Apple Developer Program](https://developer.apple.com/programs/)에 가입한다. 유료이며 승인까지 시간이 걸릴 수 있다.

### 4-2. 비밀 키와 인증서 요청 만들기

VS Code 터미널(PowerShell)에서 실행한다. 저장소 밖의 `ios-signing` 폴더에 만든다.

```powershell
New-Item -ItemType Directory -Force "$HOME\ios-signing"
```

```powershell
& "C:\Program Files\Git\usr\bin\openssl.exe" req -new -newkey rsa:2048 -nodes -keyout "$HOME\ios-signing\ios_dist.key" -out "$HOME\ios-signing\ios_dist.csr" -subj "/CN=WiFi Roaming Monitor"
```

`ios_dist.key`는 비밀 키이다. 다른 사람에게 보내거나 저장소에 올리지 말고 따로 백업한다.

### 4-3. 인증서

[인증서 페이지](https://developer.apple.com/account/resources/certificates/list)에서 **+** > **Apple Distribution**을 고르고 `ios_dist.csr`을 올린다. 받은 파일을 `ios-signing` 폴더에 `ios_dist.cer`로 저장한다.

### 4-4. App ID

[Identifiers 페이지](https://developer.apple.com/account/resources/identifiers/list)에서 **+** > **App IDs** > **App**을 고른다.

- **Bundle ID**: Explicit을 고르고 세상에 하나뿐인 이름을 적는다. 예: `com.회사이름.wifiroaming`
- **Capabilities**: **Access WiFi Information**을 반드시 켠다.

소스의 Bundle ID는 고치지 않아도 된다. 빌드할 때 프로파일에서 읽어 바꾼다.

### 4-5. 프로비저닝 프로파일

[Profiles 페이지](https://developer.apple.com/account/resources/profiles/list)에서 **+** > Distribution의 **App Store Connect**를 고르고, 위의 App ID와 인증서를 선택한다. 받은 파일을 `ios-signing` 폴더에 `app.mobileprovision`으로 저장한다. 나중에 App ID의 권한을 바꾸면 프로파일을 다시 만들어 받아야 한다.

### 4-6. App Store Connect

1. [App Store Connect](https://appstoreconnect.apple.com) > **앱** > **+** > **신규 앱**에서 플랫폼 iOS와 위의 Bundle ID를 골라 앱을 만든다. SKU는 아무 값이나 된다. 스토어에 출시하는 것이 아니라 TestFlight를 쓰기 위한 등록이다.
2. **사용자 및 액세스** > **통합** > **App Store Connect API** > **팀 키**에서 **+**를 누르고 권한을 **앱 관리**로 고른다. `.p8` 파일을 `ios-signing` 폴더에 `asc.p8`로 저장한다. **한 번만 받을 수 있다.**
3. 같은 화면의 **키 ID**와 위쪽의 **Issuer ID**를 적어 둔다.

## 5. GitHub에 서명 정보 등록

저장소 > **Settings** > **Secrets and variables** > **Actions** > **New repository secret**에서 6개를 등록한다. Secret은 저장하면 다시 볼 수 없고 빌드 로그에도 가려진다.

| Name | Secret에 넣을 값 |
|---|---|
| `IOS_DIST_KEY_BASE64` | 아래 명령 (1) |
| `IOS_DIST_CER_BASE64` | 아래 명령 (2) |
| `IOS_PROFILE_BASE64` | 아래 명령 (3) |
| `ASC_KEY_BASE64` | 아래 명령 (4) |
| `ASC_KEY_ID` | 키 ID |
| `ASC_ISSUER_ID` | Issuer ID |

명령을 하나 실행하면 값이 클립보드에 복사된다. GitHub에 붙여 넣은 뒤 다음 명령을 실행한다.

(1)

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\ios-signing\ios_dist.key")) | Set-Clipboard
```

(2)

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\ios-signing\ios_dist.cer")) | Set-Clipboard
```

(3)

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\ios-signing\app.mobileprovision")) | Set-Clipboard
```

(4)

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\ios-signing\asc.p8")) | Set-Clipboard
```

## 6. iPhone에 설치

1. GitHub의 **Actions** > **iPhone** > **Run workflow**에서 **서명해서 TestFlight에 올리기**를 켜고 실행한다.
2. 끝나면 App Store Connect > 앱 > **TestFlight**에 빌드가 나타난다. Apple이 처리하는 동안 기다려야 할 수 있다.
3. **내부 테스트** 그룹을 만들어 본인의 Apple 계정과 빌드를 추가한다. 내부 테스트는 App Store Connect에 등록된 팀원만 할 수 있다.
4. iPhone에서 App Store의 **TestFlight** 앱을 설치하고, 같은 Apple 계정으로 로그인해 앱을 설치한다.

소스를 고친 뒤에는 push하고 1번부터 다시 하면 된다. 빌드 번호는 자동으로 올라간다.

---

# 사용 방법

iOS 15 이상의 iPhone이 필요하다.

1. 처음 켜면 **정확한 위치**를 허용한다. **로컬 네트워크** 창은 영상을 처음 켤 때 뜨며, 허용하지 않으면 영상이 나오지 않는다. 알림도 허용해야 다른 앱을 볼 때 끊김을 알 수 있다.
2. **AP 이름과 채널 등록**: 메뉴 > AP 이름 등록에 다음처럼 적는다. 채널은 그 BSSID의 바로 윗줄에 적는다.

   ```text
   # 5GHz ch36
   aa:bb:cc:00:00:01=Agent1
   # 2.4GHz ch6
   aa:bb:cc:00:00:02=Agent1
   ```

   같은 시험망에서 **안드로이드 앱의 AP 이름 등록 화면을 열어 내용을 통째로 복사해 붙여 넣는 것이 가장 쉽다.** 형식이 같고 채널도 들어 있다. AP의 채널이 바뀌면 다시 등록한다. 시험 중에는 AP의 자동 채널 변경을 끄는 것이 좋다.
3. **단말 MAC**: 설정 > Wi-Fi > 현재 네트워크의 ⓘ에서 '비공개 Wi-Fi 주소'를 끄고, 표시된 'Wi-Fi 주소'를 메뉴 > 단말 MAC 직접 입력에 적는다.
4. **측정 시작**을 누른다. 다른 앱을 보거나 화면이 꺼져도 위치 기능을 이용해 계속 측정하므로 배터리를 더 쓴다. 앱 전환 화면에서 앱을 위로 밀어 끄면 측정도 끝난다.

## 한계

- 0.25초보다 짧게 다른 AP에 붙었다가 돌아오면 놓칠 수 있다. iOS가 BSSID를 얼마나 빨리 갱신하는지는 문서에 없어, AP 로그와 시각을 비교해 확인해야 한다.
- 끊김은 iOS가 Wi-Fi를 쓸 수 없다고 알린 때이다. 아주 짧은 끊김은 iOS가 알리지 않을 수 있다. 재연결은 IP를 받아 Wi-Fi를 쓸 수 있게 된 때이다.
- iPhone은 신호가 충분하면 AP를 잘 옮기지 않는다. 옮기는 시점은 iOS와 AP가 정하며 앱은 관찰만 한다.
- 데이터 경로는 iOS의 기본 경로이다. 'Wi-Fi 지원'이 앱별로 모바일 데이터를 함께 쓰는 것은 나타나지 않을 수 있다.
- TestFlight 빌드는 기간이 지나면 만료되므로 6단계로 다시 올린다.

## 문제 해결

| 증상 | 확인할 것 |
|---|---|
| Actions에 `iPhone` 작업이 없다 | `.github` 폴더가 저장소 맨 위에 있는지, 브랜치가 `main`인지 |
| `서명 준비`에서 실패 | 오류 문구에 원인이 나온다. 빠진 Secret, 프로파일의 권한, 인증서와 키의 짝을 확인한다 |
| `TestFlight에 올리기`에서 실패 | App Store Connect에 같은 Bundle ID의 앱이 있는지, API 키 권한이 '앱 관리'인지, 동의하지 않은 계약이 있는지 |
| `Undefined symbols ... libvlc_...` | VLC 배포본이 필요한 함수를 공개하지 않는 경우이다. 오류 전체를 보관한다 |
| 끊김과 재연결만 기록되고 SSID/BSSID가 비어 있다 | 무료 Apple 계정으로 서명한 앱의 정상 동작이다. 연결 여부와 끊김 시간은 권한 없이도 알 수 있어 기록하지만, 로밍과 밴드 스티어링은 판정할 수 없다 |
| 유료 계정으로 서명했는데 SSID/BSSID가 비어 있다 | 설정 > 앱 > 위치에서 '정확한 위치'. 그래도 안 되면 프로파일의 Access WiFi Information |
| 영상이 나오지 않는다 | 설정 > 개인정보 보호 및 보안 > 로컬 네트워크에서 이 앱을 허용했는지, iPhone과 서버가 서로 통신되는 망인지. 영상 자리에 나오는 VLC 상태와 오류도 확인한다. `받음`이 0이면 네트워크, `해독 영상`이 0이면 해독, `표시`가 0이면 화면 출력 쪽이다 |
| `udp://@:5000` 영상이 나오지 않는다 | 서버가 이 iPhone의 IP와 5000번 포트로 MPEG-TS 영상을 보내는지. 멀티캐스트와 브로드캐스트는 Apple의 별도 권한이 필요해 받을 수 없다 |

## 소스 구조

| 파일 | 역할 |
|---|---|
| `lib/core.dart` | 판정 규칙, 이벤트, 영상 멈춤 계산 |
| `lib/store.dart` | 로그, CSV, 설정 저장 |
| `lib/monitor.dart` | iOS가 보낸 상태를 이벤트로 기록 |
| `lib/video.dart` | 영상 접속·재접속과 화면 |
| `lib/main.dart` | 메인 화면, 메뉴, 팝업 |
| `ios/Runner/WifiMonitor.swift` | SSID·BSSID·데이터 경로 조회, 위치 권한 |
| `ios/Runner/VideoPlayer.swift` | VLC 재생과 프레임 시각 측정 |
| `ios/VlcKit` | VLC 엔진(MobileVLCKit 3.7.5) 연결. 엔진 파일은 `tool/fetch_vlc.sh`가 받는다 |
| `../.github/workflows/iphone.yml` | 자동 테스트, 빌드, TestFlight 업로드 |

VLC 엔진은 LGPL 2.1로 배포된다. 앱을 회사 밖에 배포할 때는 라이선스 조건을 확인한다.
