---
id: SU-2001
title: 지원되는 음악 서버에 관하여
category: servers
type: concept
order: 1
summary: Luma Music이 연결할 수 있는 OpenSubsonic·Subsonic 서버와 Jellyfin 라이브러리의 차이를 설명합니다.
keywords: [서버, Navidrome, OpenSubsonic, Subsonic, Jellyfin, 호환성, API]
applies_to: Luma Music 1.0 (빌드 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [add-a-server, quick-connect, cant-connect-to-server]
---

Luma Music은 음악을 제공하지 않습니다. 대신 이미 운영 중인 음악 서버에 연결해 그 보관함을 재생합니다. 앱이 이야기하는 방식은 OpenSubsonic과 Subsonic API이며, Jellyfin 서버는 인증과 재생 방식을 추가로 사용할 수 있습니다.

## 기본이 되는 서버: OpenSubsonic과 Subsonic

Navidrome을 비롯한 대부분의 자체 호스팅 음악 서버는 Subsonic API를 제공하고, 최근 서버는 여기에 OpenSubsonic 확장을 더합니다. Luma Music은 이 API로 다음을 수행합니다.

- 보관함의 아티스트, 앨범, 곡, 재생목록 읽기
- 즐겨찾기와 재생 기록 동기화
- 원본 파일 스트리밍과 서버 측 트랜스코딩 요청
- 서버가 제공하는 가사 읽기

서버가 지원하는 범위에 따라 일부 기능이 달라집니다. 예를 들어 서버가 가사 확장을 제공하지 않으면 앱은 외부 가사 제공자를 사용하거나 가사를 표시하지 않습니다.

## Jellyfin 서버

Jellyfin 계정을 추가하면 같은 서버를 Jellyfin 방식으로도 사용할 수 있습니다.

- **Quick Connect** — 암호를 입력하지 않고, 이미 로그인된 기기에서 코드를 승인해 연결합니다.
- **재생 방식 선택** — 자동, 직접 재생, 유니버설 트랜스코딩, HLS, 원본 파일, OpenSubsonic 중에서 고릅니다.
- **재생 품질 정보** — 어떤 방식으로 전달되는지, 실제 코덱이 무엇인지 확인합니다.

Jellyfin 인증은 OpenSubsonic 연결 위에 추가되는 선택 사항입니다. Jellyfin 계정을 추가하지 않아도 OpenSubsonic 방식으로 서버를 사용할 수 있습니다.

## 서버에서 준비해 두면 좋은 것

| 항목 | 이유 |
| :--- | :--- |
| HTTPS 주소와 유효한 인증서 | 아이디와 암호를 암호화해 전송합니다. |
| 사용 중인 계정의 보관함 접근 권한 | 곡과 재생목록이 보이지 않을 수 있습니다. |
| 서버의 트랜스코딩 설정 | 음질과 데이터 사용량, 재생 호환성에 영향을 줍니다. |
| OpenSubsonic 확장 | 가사, 발음, 일부 메타데이터 품질이 좋아집니다. |

## 지원하지 않는 구성

- 음악을 제공하지 않는 스트리밍 서비스(Apple Music, Spotify 등)의 계정
- Subsonic API를 제공하지 않는 단순 파일 서버나 웹 서버
- Luma Music 전용 서버 — 앱은 별도의 서버 프로그램을 제공하지 않습니다.

## 연결 준비

서버 주소와 계정이 준비되면 [Luma Music에 서버 추가하기](add-a-server.md)를 따라 연결하십시오. Jellyfin 서버에서 암호 없이 연결하려면 [Quick Connect를 사용하여 로그인하기](quick-connect.md)를 참고하십시오.

## 더 알아보기

- [Luma Music에 서버 추가하기](add-a-server.md)
- [여러 서버 및 계정 관리하기](change-server-settings.md)
- [서버에 연결할 수 없는 경우](cant-connect-to-server.md)
