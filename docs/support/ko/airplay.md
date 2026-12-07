---
id: SU-4005
title: AirPlay로 오디오 스트리밍하기
category: playback
type: task
order: 5
summary: iPhone이나 iPad의 소리를 AirPlay 기기로 보내는 방법과, 이때 달라지는 재생 동작입니다.
keywords: [AirPlay, 에어플레이, 스피커, HomePod, Apple TV, 출력, 무선]
applies_to: Luma Music 1.0 (빌드 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [play-music, crossfade, airplay-problems]
---

Luma Music은 iOS의 AirPlay 기능을 사용해 소리를 다른 기기로 보냅니다. 앱에서 재생을 시작한 뒤 지금 재생 중 화면에서 출력 기기를 고르면 됩니다.

## 필요한 사항

- AirPlay를 지원하는 기기 — HomePod, Apple TV, AirPlay 지원 스피커나 수신기
- iPhone 또는 iPad와 같은 Wi-Fi 네트워크에 있는 기기

## AirPlay로 보내기

1. 음악을 재생합니다.
2. 지금 재생 중 화면을 엽니다.
3. **AirPlay** 버튼을 탭합니다.
4. 목록에서 출력 기기를 선택합니다.

목록에는 네트워크에서 발견된 기기가 표시됩니다. 기기가 보이지 않으면 같은 Wi-Fi에 있는지, 전원이 켜져 있는지 확인하십시오.

## AirPlay로 들을 때 달라지는 점

- **크로스페이드가 적용되지 않습니다.** 무선 경로에서는 페이드가 우회되고 곡이 일반적인 방식으로 바뀝니다.
- **끊김 없는 재생이 제한될 수 있습니다.** 무선 연결의 버퍼링 때문에 연속된 트랙이 항상 이어지지는 않습니다.
- **Dolby Atmos 곡**은 시스템 플레이어를 통해 전송됩니다. 최종 음질은 출력 기기가 지원하는 형식에 따릅니다.
- **볼륨 조절**은 출력 기기의 볼륨과 함께 동작합니다.

## 출력 기기 바꾸기

재생 중에 AirPlay 버튼을 다시 탭하면 다른 기기로 바꾸거나 iPhone의 스피커로 되돌릴 수 있습니다. 재생 위치는 유지되는 경우가 대부분이지만, 기기가 바뀌는 순간에 짧은 끊김이 생길 수 있습니다.

## 연결이 끊기거나 소리가 나지 않는 경우

- 두 기기가 같은 네트워크에 있는지 확인합니다.
- 출력 기기의 전원과 볼륨을 확인합니다.
- Bluetooth와 AirPlay가 동시에 연결되어 있으면 출력이 예상과 다를 수 있습니다.
- 자세한 확인 순서는 [AirPlay를 사용할 수 없는 경우](airplay-problems.md)에 있습니다.

## 더 알아보기

- [크로스페이드 사용하기](crossfade.md)
- [백그라운드에서 음악 재생하기](background-playback.md)
- [AirPlay를 사용할 수 없는 경우](airplay-problems.md)
