---
id: SU-1003
title: Luma Music 설치 및 업데이트하기
category: getting-started
type: task
order: 3
summary: GitHub Releases에서 IPA를 설치하고, 소스를 추가해 새 빌드로 업데이트하는 방법입니다.
keywords: [설치, 업데이트, IPA, SideStore, AltStore, source.json, 재서명, 릴리스]
applies_to: Luma Music 1.0 (빌드 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [system-requirements, set-up-luma-music, report-a-problem]
---

Luma Music은 GitHub Releases의 IPA 파일로 배포됩니다. 한 번 설치한 뒤에는 설치 도구에 소스를 추가해 두면 새 빌드를 더 간단히 받을 수 있습니다.

## 필요한 사항

- iPhone 또는 iPad(iOS 18.6 이상)
- IPA를 설치할 수 있는 사이드로딩 도구 — SideStore 또는 AltStore Classic
- 도구가 요구하는 Apple ID와 서명 준비물

## 소스로 설치하거나 업데이트하기

1. 사이드로딩 도구에서 소스 추가 화면을 엽니다.
2. 다음 주소를 입력합니다.

   ```
   https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json
   ```

3. 목록에 표시되는 **Luma Music**을 선택합니다.
4. **GET** 또는 **설치**를 눌러 최신 빌드를 설치합니다.
5. 서명이 필요하면 도구의 안내에 따라 진행합니다.

소스를 추가해 두면 새 빌드가 올라왔을 때 목록에서 바로 업데이트할 수 있습니다.

## IPA 파일로 직접 설치하기

1. [Releases](https://github.com/GimGyumin/Luma-Music/releases)에서 사용할 버전의 IPA 파일을 내려받습니다.
2. 기기에서 사이드로딩 도구를 열고 IPA 가져오기 또는 파일 선택을 누릅니다.
3. 내려받은 IPA를 고르고 설치합니다.
4. 서명이 필요하면 도구의 안내에 따라 진행합니다.

## 재서명이 필요한 경우

무료 Apple ID로 서명한 앱은 일정 기간이 지나면 실행되지 않습니다. 도구가 알려 주는 시점에 다시 서명하거나 새로 설치하십시오.

- 기간과 절차는 설치 도구와 Apple 계정 종류에 따라 다릅니다.
- 재서명은 보통 앱을 삭제하지 않고 진행되므로 기기 안의 데이터가 유지됩니다.
- 도구가 앱을 삭제한 뒤 다시 설치하면 다운로드와 캐시가 함께 사라질 수 있습니다.

## 업데이트할 때 유지되는 것

같은 앱을 덮어써서 업데이트하면 일반적으로 다음 항목이 유지됩니다.

- 서버 계정과 로그인 정보
- 앱 설정과 재생 환경 설정
- 다운로드한 음악과 캐시

앱을 삭제했다가 다시 설치하면 위 데이터가 사라집니다. 서버의 보관함, 재생목록, 즐겨찾기는 서버에 있으므로 다시 로그인하면 그대로 나타납니다. 다만 다운로드는 다시 받아야 합니다.

## 버전 확인하기

1. 홈 화면 위쪽의 프로필 버튼을 탭합니다.
2. **설정**을 탭합니다.
3. 맨 아래의 **정보**를 탭합니다.

정보 화면에 앱 버전과 빌드 번호가 표시됩니다. 릴리스 노트는 [Releases](https://github.com/GimGyumin/Luma-Music/releases)에서 확인할 수 있습니다.

## 설치할 수 없는 경우

- 도구가 IPA를 거부하면 파일이 끝까지 내려받았는지, 최신 릴리스의 파일인지 확인합니다.
- 서명이 실패하면 도구에 등록된 Apple 계정 상태와 남은 기기 수를 확인합니다.
- 앱이 실행 직후 종료되면 [Luma Music이 예기치 않게 종료되거나 반응하지 않는 경우](app-stability.md)를 참고하십시오.
- 설치 도구 자체의 문제는 해당 도구의 안내를 따릅니다. Luma Music은 설치 도구를 제공하거나 지원하지 않습니다.

## 더 알아보기

- [iPhone 또는 iPad에서 Luma Music 설정하기](set-up-luma-music.md)
- [지원되는 음악 서버에 관하여](supported-servers.md)
- [Luma Music 지원에 문제 리포트하기](report-a-problem.md)
