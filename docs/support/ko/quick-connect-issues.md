---
id: TS-1003
title: Quick Connect 인증 코드가 표시되지 않거나 로그인이 완료되지 않는 경우
category: troubleshooting
type: troubleshooting
order: 3
summary: Quick Connect 항목이 없을 때, 코드가 사라질 때, 승인 후에도 로그인이 안 될 때의 확인 순서입니다.
keywords: [Quick Connect, 인증 코드, 코드 없음, 승인, 로그인 안 됨, Jellyfin, 퀵 커넥트, 코드 안 뜸]
applies_to: Luma Music 1.0 (빌드 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [quick-connect, cant-sign-in, supported-servers]
---

Quick Connect는 Jellyfin 서버에서만 제공되며, 서버 설정에서 켜져 있어야 합니다. 코드가 보이지 않거나 승인 후 진행되지 않을 때 다음을 확인합니다.

## 시작하기 전에

- 서버가 Jellyfin이고 Quick Connect가 켜져 있는지 확인합니다. 서버 관리자 화면에서 Quick Connect 항목을 확인합니다.
- 다른 기기에서 Jellyfin에 로그인되어 있어야 코드를 승인할 수 있습니다.
- 서버 주소가 앱과 승인 화면에서 동일하게 보이는지 확인합니다.

## Quick Connect 항목이 보이지 않는 경우

1. 서버 주소가 Jellyfin 서버를 가리키는지 확인합니다.
2. 서버 관리자 설정에서 Quick Connect가 활성화되어 있는지 확인합니다.
3. 서버를 재시작한 뒤 앱을 완전히 종료하고 다시 엽니다.
4. 그래도 항목이 없으면 **사용자 이름 및 암호**로 로그인합니다.

## 코드가 표시되었다가 사라지는 경우

- 코드는 일정 시간이 지나면 만료됩니다.
- 앱을 백그라운드로 보내면 iOS가 앱을 일시 정지해 승인 확인이 멈춥니다. 앱으로 돌아와 남은 시간 안에 승인을 마치거나, 새 코드를 받습니다.
- 화면을 닫았다가 다시 열면 새 코드가 발급됩니다. 서버에는 새 코드를 입력해야 합니다.

## 승인했는데 로그인이 완료되지 않는 경우

1. 서버 화면에서 코드가 실제로 승인되었는지 확인합니다.
2. 앱과 서버의 주소가 같은지 확인합니다. 내부 주소로 코드를 승인하고 외부 주소로 로그인하면 연결이 완료되지 않을 수 있습니다.
3. 서버의 시간이 정확한지 확인합니다. 시간이 크게 틀어지면 코드 검증이 실패합니다.
4. 앱에서 **Quick Connect 다시 시도**를 탭하고 새 코드를 승인합니다.
5. 계속 실패하면 사용자 이름과 암호로 로그인합니다.

## 로그인이 계속 무한히 표시되는 경우

- 서버가 응답하지 않으면 화면이 오래 유지될 수 있습니다. 네트워크를 확인하고 앱을 다시 엽니다.
- 승인 확인은 약 10분 동안 이어지며, 그 뒤에는 다시 시도할 수 있는 상태가 됩니다.
- 이 상태가 반복되면 서버 로그에서 Quick Connect 요청이 보이는지 확인하고 [문제 리포트](report-a-problem.md)에 서버 버전과 함께 알려 주세요.

## 더 알아보기

- [Quick Connect를 사용하여 로그인하기](quick-connect.md)
- [로그인할 수 없는 경우](cant-sign-in.md)
- [Luma Music 지원에 문제 리포트하기](report-a-problem.md)
