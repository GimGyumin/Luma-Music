---
id: SU-1002
title: Luma Music의 시스템 요구 사항
category: getting-started
type: reference
order: 2
summary: Luma Music을 설치하고 사용하는 데 필요한 기기, 운영 체제, 서버, 네트워크 조건입니다.
keywords: [시스템 요구 사항, iOS 18.6, iPadOS, 기기, 서버, 네트워크, 저장 공간]
applies_to: Luma Music 1.0 (빌드 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [about-luma-music, install-and-update, supported-servers]
---

Luma Music은 iPhone과 iPad에서 동작하며, 직접 운영하는 음악 서버가 있어야 음악을 재생할 수 있습니다. 아래 조건을 확인한 뒤 설치하십시오.

## 기기 및 운영 체제

| 항목 | 요구 사항 |
| :--- | :--- |
| 기기 | iPhone 또는 iPad |
| 운영 체제 | iOS 18.6 이상, iPadOS 18.6 이상 |
| 화면 | 세로 및 가로 방향 모두 지원 |
| Mac, Apple Watch, Apple TV | 지원하지 않습니다. |

Luma Music은 iPhone과 iPad용으로 빌드된 앱입니다. Mac에서 iPhone용 앱을 실행하는 방식은 지원하지 않으며, macOS용 Luma Music 앱도 아직 없습니다. Apple Watch 앱도 제공하지 않습니다.

## 음악 서버

Luma Music은 음악을 직접 제공하지 않으므로, 다음 중 하나가 필요합니다.

- Navidrome처럼 OpenSubsonic 또는 Subsonic API를 제공하는 서버
- 지원되는 Jellyfin 라이브러리 — Jellyfin 계정으로 추가 인증하면 재생 품질과 재생 방식을 더 세밀하게 고를 수 있습니다.

서버 주소(예: `music.example.com`)와 그 서버의 사용자 이름·암호가 있어야 합니다. 서버 종류별 차이는 [지원되는 음악 서버에 관하여](supported-servers.md)에서 설명합니다.

## 네트워크

- 서버에 연결할 수 있는 네트워크가 필요합니다. 같은 네트워크의 서버라면 Wi-Fi로 연결합니다.
- 셀룰러에서도 재생할 수 있지만 데이터 사용량이 늘어납니다. 품질과 다운로드 설정은 [오디오 품질 변경하기](audio-quality.md)와 [음악을 다운로드하여 오프라인으로 재생하기](downloads.md)를 참고하십시오.
- 서버 주소에 `https://`를 붙이면 통신이 암호화됩니다. Luma Music은 `http://` 주소도 허용하지만, 이 경우 아이디와 암호가 암호화되지 않은 채 전송될 수 있습니다.
- 처음 서버를 찾을 때 로컬 네트워크 접근 권한을 요청할 수 있습니다. 허용하지 않아도 주소를 직접 입력해 연결할 수 있습니다.

## 저장 공간

앱 자체 외에 다음 데이터가 기기에 저장됩니다.

- 보관함 정보와 앨범 커버 축소본
- 다운로드한 음악 파일
- 스트리밍 캐시
- 가사 캐시와 번역 결과

다운로드와 캐시는 저장 공간을 많이 사용할 수 있습니다. 필요한 공간은 보관함 크기와 다운로드 품질에 따라 달라지므로, 여유 공간을 확인하고 시작하십시오. 사용량은 **설정 → 저장 공간**에서 확인하고 정리할 수 있습니다.

## 설치 도구

App Store와 TestFlight에서는 아직 설치할 수 없습니다. IPA 파일을 설치하려면 SideStore, AltStore 같은 사이드로딩 도구가 필요하고, 도구에 따라 Apple ID와 컴퓨터 또는 보조 기기가 필요합니다. 필요한 준비물은 사용하는 도구의 안내를 따르십시오.

## 기능별 추가 조건

| 기능 | 추가로 필요한 것 |
| :--- | :--- |
| Siri, 단축어 | 단축어 앱과 Siri 사용 설정 |
| 위젯 | 홈 화면 또는 잠금 화면에 위젯 추가 |
| AirPlay | 같은 네트워크의 AirPlay 지원 기기 |
| ListenBrainz | ListenBrainz 계정과 토큰 |
| 가사 번역(OpenAI) | 사용자가 발급한 OpenAI API 키 |
| 외부 메타데이터 | 인터넷 연결 — 앨범·아티스트 정보를 외부에서 보강할 때만 사용합니다. |

## 더 알아보기

- [Luma Music 설치 및 업데이트하기](install-and-update.md)
- [iPhone 또는 iPad에서 Luma Music 설정하기](set-up-luma-music.md)
- [지원되는 음악 서버에 관하여](supported-servers.md)
