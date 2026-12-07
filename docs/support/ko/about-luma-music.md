---
id: SU-1001
title: Luma Music에 관하여
category: getting-started
type: concept
order: 1
summary: Luma Music이 무엇을 하고 무엇을 하지 않는지, 어떤 서버와 함께 쓰는 앱인지 설명합니다.
keywords: [Luma Music, 소개, 음악 클라이언트, Navidrome, OpenSubsonic, Jellyfin, 오픈소스]
applies_to: Luma Music 1.0 (빌드 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [system-requirements, supported-servers, set-up-luma-music]
---

Luma Music은 직접 운영하는 음악 서버의 음악을 iPhone과 iPad에서 재생하는 앱입니다. Apple Music이나 Spotify처럼 음악을 제공하는 서비스가 아니라, 이미 가지고 있는 음악 보관함을 불러와 듣는 클라이언트입니다.

## Luma Music이 하는 일

Luma Music은 음악 서버에 연결해 보관함을 불러오고, 그 음악을 찾고, 정리하고, 재생합니다.

- 서버의 앨범, 아티스트, 곡, 재생목록, 즐겨찾기를 앱 안에서 탐색합니다.
- 서버가 보내 주는 파일을 그대로 재생하거나, 필요하면 서버에 변환을 요청해 재생합니다.
- 원하는 곡과 앨범을 기기에 다운로드해 네트워크 없이 재생합니다.
- 동기화된 가사를 표시하고, 지원되는 경우 번역과 발음을 함께 보여 줍니다.
- Siri, 단축어, 위젯, 홈 화면의 음악 정보와 연결됩니다.

## Luma Music이 하지 않는 일

- **음악을 제공하지 않습니다.** 앱에는 카탈로그가 없고, 음악은 사용자의 서버에 있습니다.
- **음악 파일을 서버에 올리지 않습니다.** 보관함의 추가와 정리는 서버에서 합니다.
- **계정을 만들어 주지 않습니다.** 서버에 이미 있는 계정으로 로그인합니다.
- **Apple Music 구독과 연동하지 않습니다.** Luma Music은 Apple Music의 카탈로그, 보관함 동기화, DRM 파일을 사용하지 않습니다.

## 필요한 것

Luma Music을 쓰려면 다음 세 가지가 필요합니다.

1. iPhone(iOS 18.6 이상) 또는 iPad(iPadOS 18.6 이상)
2. 접근할 수 있는 음악 서버 — Navidrome 같은 OpenSubsonic 호환 서버, 또는 지원되는 Jellyfin 라이브러리
3. 그 서버의 계정과 서버 주소

서버가 없으면 Luma Music을 설치해도 재생할 음악이 없습니다. 서버 준비는 [지원되는 음악 서버에 관하여](supported-servers.md)에서 설명합니다.

## Luma Music의 구성

앱은 네 개의 탭으로 나뉩니다.

| 탭 | 하는 일 |
| :--- | :--- |
| 검색 | 보관함에서 곡, 앨범, 아티스트를 찾습니다. |
| 홈 | 최근 들은 음악과 추천, 보관함 요약을 보여 줍니다. |
| 찾아보기 | 새로 추가된 음악과 장르별 항목을 살펴봅니다. |
| 보관함 | 최근 추가, 아티스트, 앨범, 곡, 다운로드, 재생목록을 엽니다. |

iPhone에서는 아래쪽 탭 막대에, iPad에서는 사이드바에 탭이 표시됩니다. 설정은 홈 화면 위쪽의 프로필 버튼을 탭한 뒤 **설정**을 선택해 엽니다.

## 배포 방식

Luma Music은 오픈소스 프로젝트이며, 현재 GitHub Releases에서 IPA 파일로 배포됩니다. App Store나 TestFlight로는 아직 배포되지 않습니다. 따라서 SideStore, AltStore 같은 사이드로딩 도구로 설치하며, 무료 Apple ID로 서명한 경우 도구의 안내에 따라 주기적으로 다시 서명해야 합니다. 자세한 내용은 [Luma Music 설치 및 업데이트하기](install-and-update.md)를 참고하십시오.

## 더 알아보기

- [Luma Music의 시스템 요구 사항](system-requirements.md)
- [iPhone 또는 iPad에서 Luma Music 설정하기](set-up-luma-music.md)
- [Luma Music 및 개인정보 보호](privacy.md)
