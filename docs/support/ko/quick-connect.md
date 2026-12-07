---
id: SU-2003
title: Quick Connect를 사용하여 로그인하기
category: servers
type: task
order: 3
summary: Jellyfin 서버에서 암호 없이 인증 코드를 승인해 Luma Music에 로그인하는 방법과 제한 사항입니다.
keywords: [Quick Connect, 퀵 커넥트, Jellyfin, 인증 코드, 코드 승인, 암호 없이 로그인]
applies_to: Luma Music 1.0 (빌드 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [add-a-server, cant-sign-in, supported-servers]
---

Quick Connect는 Jellyfin 서버에서 암호를 입력하지 않고 로그인하는 방법입니다. Luma Music이 코드를 보여 주면, 이미 Jellyfin에 로그인된 기기나 서버 관리 화면에서 그 코드를 승인합니다.

## 필요한 사항

- Jellyfin 서버 — 서버 설정에서 **Quick Connect**가 켜져 있어야 합니다.
- Luma Music과 같은 서버에 접근할 수 있는 네트워크
- 코드를 승인할 수 있는 기기 — Jellyfin 웹 관리 화면, 또는 Jellyfin에 이미 로그인된 다른 앱

## 인증 코드 받기

1. Luma Music을 열고 서버 주소를 입력합니다.
2. 로그인 방법 화면에서 **Quick Connect**를 탭합니다.
3. 화면에 표시되는 코드를 확인합니다.

서버가 Quick Connect를 켜 두지 않았으면 이 항목이 나타나지 않습니다. 이때는 사용자 이름과 암호로 로그인하십시오.

## 서버에서 코드 승인하기

1. Jellyfin 웹 화면에 관리자 또는 사용자로 로그인합니다.
2. 사용자 설정에서 **Quick Connect**를 엽니다.
3. Luma Music에 표시된 코드를 입력하고 승인합니다.
4. Luma Music 화면으로 돌아옵니다.

승인이 확인되면 앱이 자동으로 로그인하고 보관함 준비를 시작합니다. 승인 확인은 짧은 간격으로 이루어지므로, 서버에서 승인한 뒤 앱 화면으로 돌아오면 곧 이어집니다.

## 코드가 만료되거나 시간이 지난 경우

- 코드는 일정 시간이 지나면 만료됩니다. Luma Music은 약 10분 동안 승인을 확인합니다.
- 시간이 지나면 화면에 다시 시도할 수 있는 버튼이 표시됩니다. **Quick Connect 다시 시도**를 탭해 새 코드를 받으십시오.
- 새 코드를 받았다면 서버에 입력하는 코드도 새 코드로 바뀝니다.

## 앱을 백그라운드로 보낸 경우

Luma Music은 화면이 열려 있는 동안 짧은 간격으로 승인 여부를 확인합니다. 앱을 백그라운드로 보내면 iOS가 앱을 일시 정지할 수 있어 확인이 멈춥니다. 이 경우 앱으로 돌아와 남은 시간 안에 승인을 마치면 로그인이 이어지고, 시간이 지났다면 코드를 다시 받아야 합니다.

Luma Music은 Live Activity로 인증을 대신 유지하지 않습니다. 보관함 준비 중에는 Live Activity가 진행 상황을 보여 주지만, Quick Connect 인증을 백그라운드에서 계속 실행하는 기능은 아닙니다.

## 승인했는데 로그인되지 않는 경우

- 서버와 앱이 같은 서버 주소를 보고 있는지 확인합니다. 내부 주소와 외부 주소가 다르면 승인이 다른 곳에 적용될 수 있습니다.
- 서버 시간이 크게 틀어져 있으면 코드 검증이 실패할 수 있습니다.
- 승인 후에도 진행되지 않으면 **Quick Connect 다시 시도**를 탭한 뒤, 서버 화면에서 새 코드를 승인합니다.

자세한 확인 순서는 [Quick Connect 인증 코드가 표시되지 않거나 로그인이 완료되지 않는 경우](quick-connect-issues.md)에 있습니다.

## 암호 로그인으로 바꾸기

Quick Connect 대신 사용자 이름과 암호를 쓰려면 로그인 방법 화면에서 **변경**을 탭하고 **사용자 이름 및 암호**를 선택합니다. Jellyfin 계정의 암호를 입력하면 됩니다.

## 더 알아보기

- [Luma Music에 서버 추가하기](add-a-server.md)
- [지원되는 음악 서버에 관하여](supported-servers.md)
- [로그인할 수 없는 경우](cant-sign-in.md)
