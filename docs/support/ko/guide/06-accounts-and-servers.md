---
id: MAN-06
title: 6. 계정 및 서버
category: manual
type: reference
order: 06
summary: 서버 추가와 로그인, Quick Connect, 서버 설정 변경, 로그아웃을 설명합니다.
keywords: [설명서, 계정, 서버, 로그인, Quick Connect, 로그아웃]
applies_to: Luma Music 1.0 (빌드 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [add-a-server, quick-connect, change-server-settings]
---

Luma Music은 사용자의 서버에 로그인해 동작합니다. 이 장에서는 연결 방법과 계정 관리, 로그아웃의 의미를 설명합니다.

## 지원 서버

- OpenSubsonic 또는 Subsonic API를 제공하는 서버 — Navidrome 등
- Jellyfin 서버 — 인증과 재생 방식을 추가로 사용

Jellyfin 인증은 OpenSubsonic 연결 위에 추가됩니다.

## 서버 추가

1. 홈 위쪽의 프로필 버튼을 탭합니다.
2. 서버가 없으면 계정 화면에 **서버 없음**이 표시됩니다.
3. 서버 추가 화면에서 주소를 입력합니다. `https://`는 자동으로 붙습니다.
4. **연결**을 탭하고 사용자 이름과 암호를 입력합니다.

같은 Wi-Fi에 서버가 있으면 **주변 서버**에서 골라도 됩니다. 역방향 프록시가 인증 헤더를 요구하면 **사용자 지정 헤더**에 추가합니다.

## Quick Connect

Jellyfin 서버에서 암호 없이 로그인하는 방법입니다.

1. 서버 주소를 입력하고 **Quick Connect**를 탭합니다.
2. 화면의 코드를 확인합니다.
3. Jellyfin 웹의 Quick Connect에서 코드를 승인합니다.
4. 앱이 자동으로 로그인합니다.

코드는 약 10분 동안 유효합니다. 앱을 백그라운드로 보내면 확인이 멈출 수 있습니다. Live Activity는 인증을 대신 유지하지 않습니다.

## 서버 설정 변경

프로필 버튼 → **서버** 행에서 서버 구성을 엽니다.

- 표시 이름과 주소 변경
- 사용자 이름과 암호 다시 입력
- 사용자 지정 헤더 관리

주소를 바꾸면 새 주소로 연결을 확인합니다.

## 암호 변경

**계정 → 계정 정보 → 암호 변경**에서 서버의 암호를 바꿀 수 있습니다. 앱은 서버와 기기의 Keychain을 함께 갱신합니다.

## 로그아웃

**계정 → 로그아웃**은 기기에서 서버 계정, 다운로드, 캐시, 커버, 가사 캐시, 고정 항목, 검색 기록, 대기열을 지웁니다. 앱 설정과 기기의 청취 기록은 유지됩니다.

서버의 보관함과 재생목록은 지워지지 않으며, 다시 로그인하면 그대로 나타납니다. 다운로드는 다시 받아야 합니다.

## 현재 빌드의 제한

한 번에 하나의 서버를 활성 서버로 사용합니다. 다른 서버로 바꾸려면 로그아웃한 뒤 새 서버로 로그인하십시오.

## 더 알아보기

- [Luma Music에 서버 추가하기](../add-a-server.md)
- [Quick Connect를 사용하여 로그인하기](../quick-connect.md)
- [서버 설정 변경 및 로그아웃하기](../change-server-settings.md)
