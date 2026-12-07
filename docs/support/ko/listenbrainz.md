---
id: SU-9002
title: ListenBrainz 연결하기
category: privacy
type: task
order: 2
summary: ListenBrainz 계정을 연결해 재생 기록을 보내고, 비슷한 아티스트와 새 음악 추천을 받는 방법입니다.
keywords: [ListenBrainz, 스크로블, 청취 기록, 추천, 토큰, 연결 해제]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [privacy, external-services, play-music]
---

ListenBrainz는 공개 음악 기록 서비스입니다. Luma Music을 연결하면 재생 기록을 보내고, 그 기록을 바탕으로 새 음악과 비슷한 아티스트를 앱에서 볼 수 있습니다.

## 필요한 사항

- ListenBrainz 계정(listenbrainz.org)
- 재생 기록 전송에 사용할 사용자 토큰

## 추천용으로 연결하기

1. 홈 위쪽의 프로필 버튼을 탭합니다.
2. **ListenBrainz**를 탭합니다.
3. **사용자 이름**을 입력합니다.
4. **연결**을 탭합니다.
5. 연결되면 상태가 표시됩니다.

이 단계는 추천을 받기 위한 연결입니다. 재생 기록 전송은 아래에서 따로 켭니다.

## 재생 기록 전송 켜기

1. ListenBrainz 화면에서 **ListenBrainz로 재생 기록 보내기**를 켭니다.
2. ListenBrainz 웹사이트에서 발급한 **사용자 토큰**을 입력합니다.
3. 연결을 확인합니다.

토큰은 Keychain에 저장됩니다.

> **참고**: 서버가 이미 ListenBrainz로 재생 기록을 보내고 있다면 이 옵션을 켜지 마십시오. 같은 기록이 두 번 전송될 수 있습니다.

## 보내는 정보

전송을 켜면 곡 제목, 아티스트, 앨범, 재생 시각이 ListenBrainz로 전송됩니다. 이 정보는 ListenBrainz 계정에 저장되며, 서비스의 공개 설정에 따라 공개될 수 있습니다.

## 연결 해제하기

- **연결 해제**를 탭하면 계정 연결이 끊어지고 추천 데이터를 더 이상 받지 않습니다.
- **이름 삭제**를 사용하면 기기에 저장된 사용자 이름도 지웁니다.
- 재생 기록 전송을 끄면 이후 기록은 전송되지 않습니다.

## 추천이 보이지 않는 경우

- 듣기 기록이 충분히 쌓여야 추천이 의미 있게 나타납니다.
- **설정 → 음악 → 기록**의 **청취 기록 사용**이 꺼져 있으면 앱이 재생 기록을 쌓지 않습니다.
- 네트워크가 없으면 추천과 새 음악 정보를 불러오지 못합니다.

## 더 알아보기

- [Luma Music 및 개인정보 보호](privacy.md)
- [외부 서비스와 메타데이터 보강 관리하기](external-services.md)
- [음악 재생하기](play-music.md)
