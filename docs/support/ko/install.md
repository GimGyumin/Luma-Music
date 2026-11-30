# 설치와 업데이트

Luma Music IPA를 설치하고, 새 빌드가 나오면 업데이트하는 방법입니다.

## 필요한 것

- iPhone(iOS 18.6 이상) 또는 iPad(iPadOS 18.6 이상)
- 사이드로딩 도구: SideStore, AltStore Classic 또는 IPA를 서명해 설치할 수 있는 도구
- 서명에 쓸 Apple ID

> **참고**: Luma Music은 아직 App Store나 TestFlight로 배포되지 않습니다. 1.0과 TestFlight, App Store 계획은 [로드맵](../../ROADMAP.md)에 있습니다.

## 방법 1: 설치 소스로 한 번에 설치

설치 소스를 추가하면 새 RC 빌드가 업데이트로 나타납니다. IPA를 직접 내려받아 서명할 필요가 없습니다.

1. SideStore 또는 AltStore Classic에서 Sources로 이동합니다.
2. 추가(+)를 누르고 아래 주소를 붙여 넣습니다.

```text
https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json
```

3. 목록에서 Luma Music을 열고 받기를 누릅니다.
4. 업데이트가 있으면 소스 화면에 새 버전으로 표시됩니다.

AltSource 미리보기에서도 소스 내용을 확인할 수 있습니다: [AltSource Viewer](https://therealfoxster.github.io/altsource-viewer/view/app/?source=https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json&id=com.kyumin.Music.Luma)

## 방법 2: IPA 직접 설치

1. [Releases](https://github.com/GimGyumin/Luma-Music/releases)에서 최신 RC의 IPA를 내려받습니다.
2. 사이드로딩 도구에서 IPA를 열어 설치합니다.
3. 도구가 안내하는 서명 절차를 따릅니다.

## 서명이 만료되면

무료 Apple ID로 서명한 앱은 일정 기간이 지나면 실행되지 않습니다. 만료되면 사이드로딩 도구에서 다시 서명합니다.

- SideStore와 AltStore는 각자의 방식으로 재서명을 안내합니다.
- 재서명해도 다운로드와 설정은 유지됩니다.
- 로그인 정보는 Keychain에 있어 앱을 다시 설치해도 남을 수 있지만, 서명 방식이 바뀌면 다시 로그인해야 할 수 있습니다.

## 업데이트하기

- **설치 소스를 쓴 경우**: 소스 화면에서 새 버전을 받습니다.
- **IPA를 직접 쓰는 경우**: 새 IPA를 내려받아 같은 방식으로 설치합니다.
- 업데이트 후 첫 실행에서 보관함을 다시 준비할 수 있습니다. 큰 보관함은 시간이 걸립니다.
- 다운로드는 서명이 유지되면 그대로 남습니다.

## 설치 후 첫 실행

1. 언어를 고릅니다.
2. 서버 주소와 계정을 입력합니다.
3. 저장 공간 설정과 앨범 커버 준비를 지나갑니다.
4. 인덱싱이 끝나면 보관함을 사용합니다.

## 설치가 안 될 때

- 도구가 최신 버전인지 확인합니다.
- iOS 버전이 18.6 이상인지 확인합니다.
- 기기에 이미 같은 번들 ID의 앱이 있으면 먼저 지웁니다.
- 서명에 쓴 Apple ID의 기기 등록 한도를 확인합니다.
- 그래도 실패하면 도구의 오류 메시지를 그대로 적어 [문제 신고](https://github.com/GimGyumin/Luma-Music/issues/new/choose)에 남깁니다.

## 더 알아보기

- [Luma Music 시작하기](getting-started.md) — 첫 설정
- [서버 연결과 호환성](servers.md) — 로그인 문제
- [문제 해결](troubleshooting.md) — 설치 후 문제
- [Releases](https://github.com/GimGyumin/Luma-Music/releases) — 빌드별 릴리스 노트

---

도움이 더 필요하신가요? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [문제 신고](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
