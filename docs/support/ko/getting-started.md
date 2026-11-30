# Luma Music 시작하기

Luma Music은 직접 운영하는 음악 서버의 보관함을 iPhone과 iPad에서 재생하는 앱입니다.

Luma는 음악을 제공하거나 보관하지 않습니다. Navidrome, OpenSubsonic 호환 서버, 지원되는 Jellyfin 보관함 중 하나와 내 계정이 필요합니다.

## 필요한 것

- iPhone(iOS 18.6 이상) 또는 iPad(iPadOS 18.6 이상)
- 직접 운영하거나 접근 권한이 있는 음악 서버
- IPA를 설치할 수 있는 사이드로딩 도구(예: SideStore, AltStore)
- 서버 주소와 사용자 이름, 비밀번호

## 1. Luma Music 설치하기

1. [Releases](https://github.com/GimGyumin/Luma-Music/releases)에서 최신 RC 빌드의 IPA를 내려받습니다.
2. 사이드로딩 도구에 IPA를 열어 설치합니다.
3. 도구가 요구하는 서명 절차를 따릅니다. 무료 Apple ID로 서명한 앱은 도구의 안내에 따라 주기적으로 다시 서명해야 합니다.

더 빠른 방법은 설치 소스를 한 번 추가하는 것입니다. [설치와 업데이트](install.md)에서 소스 주소와 단계를 확인하세요.

> **참고**: Luma Music은 아직 App Store나 TestFlight로 배포되지 않습니다. 배포 계획은 [로드맵](../../ROADMAP.md)에 정리되어 있습니다.

## 2. 서버 연결하기

1. Luma를 열고 표시 언어를 고릅니다.
2. 서버 주소를 입력합니다. 예: `music.example.com`. `https://`는 자동으로 붙습니다.
3. 사용자 이름과 비밀번호를 입력합니다.
4. 서버가 퀵 커넥트를 지원하면 비밀번호 대신 승인 코드로 연결할 수 있습니다.
5. 연결이 확인되면 저장 공간 설정, 앨범 커버 준비, 소개 화면이 이어집니다.

> **중요**: `http://` 주소는 암호화되지 않습니다. Luma가 경고하면 신뢰하는 네트워크에서만 계속하세요.

## 3. 라이브러리 준비 기다리기

첫 연결 뒤 Luma가 보관함을 인덱싱합니다. 진행 상황은 준비 화면과 라이브 액티비티에서 확인합니다.

- 인덱싱이 끝나면 검색, Siri, 단축어, Spotlight에서 곡과 앨범을 찾을 수 있습니다.
- 큰 보관함은 준비에 시간이 걸립니다. 앱을 닫아도 준비는 이어집니다.

## 4. 첫 재생

1. 홈에서 앨범이나 재생 목록을 고릅니다.
2. 곡을 눌러 재생을 시작합니다.
3. 재생 화면에서 가사, 대기열, 음질을 확인합니다.
4. 자주 듣는 항목은 ‘홈에 고정’으로 홈 맨 위에 둘 수 있습니다.

## 5. 내 방식으로 맞추기

- **음질**: 설정 → 오디오 → 오디오 품질
- **곡 전환**: 설정 → 오디오 → 노래 전환
- **가사와 번역**: 설정 → 화면 및 가사 → 가사 및 번역
- **다운로드**: 설정 → 다운로드
- **위젯**: 홈 화면 길게 누르기 → 위젯 추가 → Luma

## 문제가 생기면

- 연결이 안 되면 [서버 연결과 호환성](servers.md)을 확인합니다.
- 재생이 끊기면 [문제 해결](troubleshooting.md)의 확인 순서를 따릅니다.
- 그래도 해결되지 않으면 [Discussions](https://github.com/GimGyumin/Luma-Music/discussions)에 질문하거나 [문제를 신고](https://github.com/GimGyumin/Luma-Music/issues/new/choose)합니다.

## 더 알아보기

- [서버 연결과 호환성](servers.md) — 지원 서버, 퀵 커넥트, 역방향 프록시
- [설치와 업데이트](install.md) — 설치 소스와 새 빌드 받기
- [음질과 Dolby Atmos](audio-quality.md) — 무손실과 공간 음향
- [문제 해결](troubleshooting.md) — 증상별 확인 순서

---

도움이 더 필요하신가요? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [문제 신고](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
