---
id: MAN-10
title: 10. 개인정보 보호
category: manual
type: reference
order: 10
summary: 앱이 기기에 저장하는 정보, 외부로 보내는 정보, 데이터를 관리하는 방법을 설명합니다.
keywords: [설명서, 개인정보, 보안, Keychain, 진단, 데이터 삭제]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [privacy, external-services, change-server-settings]
---

Luma Music은 앱 운영자의 계정을 만들지 않습니다. 계정과 보관함은 사용자의 서버에 있고, 앱은 기기에 필요한 정보만 저장합니다.

## 기기에 저장되는 것

- 서버 주소, 표시 이름, 사용자 이름
- 서버 암호, Jellyfin 토큰, 사용자 지정 헤더 — Keychain
- ListenBrainz 토큰, OpenAI API 키 — Keychain
- 보관함 정보, 즐겨찾기, 재생목록 메타데이터
- 다운로드, 캐시, 커버
- 재생 기록, 대기열, 검색 기록

이 데이터는 기기에만 저장되며 iCloud와 동기화되지 않습니다.

## 기기 밖으로 나가는 것

- **사용자의 서버** — 보관함 조회, 재생, 다운로드, 동기화
- **LRCLIB** — 외부 가사 사용 시 곡 정보
- **MusicBrainz, Wikipedia, Spotify** — 정보 보강이 켜져 있을 때
- **ListenBrainz** — 전송을 켰을 때 재생 기록
- **OpenAI** — 번역 엔진을 OpenAI로 골랐을 때 가사 텍스트
- **GitHub** — 앱 안 도움말 문서
- **Firebase** — 진단 공유를 직접 켰을 때만

## 진단

진단 공유는 기본으로 꺼져 있습니다. 켜면 성능과 충돌 정보를 보내며, 앱 안내에 따르면 곡 제목, 가사, 계정 정보, 서버 주소는 제외됩니다.

## 데이터 관리

- 저장 공간에서 캐시와 다운로드 정리
- 검색 화면에서 검색 기록 지우기
- ListenBrainz 연결 해제
- 로그아웃으로 기기 데이터 삭제

## 앱이 하지 않는 것

- 광고 표시, 사용자 추적
- 데이터 판매
- 서버의 음악 삭제

## 법적 문서

이 설명서는 앱의 동작을 설명하며 개인정보 처리방침이 아닙니다. 배포 방식이나 데이터 처리 범위가 바뀌면 별도의 법적 검토가 필요합니다.

## 더 알아보기

- [Luma Music 및 개인정보 보호](../privacy.md)
- [외부 서비스와 메타데이터 보강 관리하기](../external-services.md)
- [서버 설정 변경 및 로그아웃하기](../change-server-settings.md)
