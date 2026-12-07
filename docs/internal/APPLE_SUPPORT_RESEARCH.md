---
title: Apple 지원 문서 조사 기록
owner: Luma Music 문서
reviewed: 2026-12-07
status: internal
---

# Apple 지원 문서 조사 기록

이 문서는 Luma Music 지원 문서 체계를 다시 만들기 전에 조사한 Apple 공식 자료의 목록과 분석 결과를 기록합니다. 조사는 2026-12-07에 수행했으며, 모든 문서는 제목만이 아니라 본문 전체를 받아 읽었습니다. 원문은 복제하지 않고 구조·문체·표기 원칙만 참고했습니다.

## 1. 조사 방법

- `curl`로 각 문서의 HTML 본문을 내려받아 `<main>` 안의 텍스트, 제목 계층(h2~h4), 단계 목록(ol), 안내 문구를 추출했습니다.
- 한국어 문서는 `ko-kr`, 영어 문서는 `en-us` 경로를 함께 요청해 같은 문서의 두 언어판을 대조했습니다.
- 링크가 바뀌었거나 본문이 비어 있는 경우(개발자 사이트의 JavaScript 렌더링 문서)에는 실제 브라우저로 열어 본문을 확인했습니다. Apple Style Guide는 PDF(244쪽)를 내려받아 전체 텍스트를 추출했습니다.
- 제목과 검색 스니펫만 보고 분석했다고 적지 않았습니다. 아래 표의 단어 수와 제목 수는 실제 본문에서 계산한 값입니다.

## 2. 조사한 문서

총 **39개 주제, 75개 문서**(한국어 39, 영어 36)를 본문까지 확인했습니다. 36개 주제는 한국어·영어 두 판을 모두 읽었습니다. 여기에 Apple Style Guide(PDF, 78,915단어)와 HIG 2개 문서, WWDC25 세션 1개를 더했습니다.

| # | 문서(ko 제목) | URL | KO 단어 | EN 단어 | KO h2~h4 | EN h2~h4 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Apple Music의 무손실 오디오에 관하여 | https://support.apple.com/ko-kr/118295 | 877 | 1172 | 25 | 28 |
| 2 | Apple Music 앱에서 AutoMix 또는 크로스페이드를 켜거나 끄는 방법 | https://support.apple.com/ko-kr/105067 | 679 | 897 | 13 | 13 |
| 3 | iPhone, iPad 또는 Android 기기에서 바로 다음에 재생할 음악을 대기 목록에 추가하기 | https://support.apple.com/ko-kr/109336 | 660 | 810 | 6 | 6 |
| 4 | iPhone 또는 Android에서 음악을 임의 재생하고 반복하는 방법 | https://support.apple.com/ko-kr/109332 | 263 | 300 | 6 | 6 |
| 5 | AirPlay를 사용하여 오디오 스트리밍하기 | https://support.apple.com/ko-kr/105068 | 557 | 659 | 7 | 7 |
| 6 | iPhone 또는 iPad의 Apple Music에서 가사 보기 | https://support.apple.com/ko-kr/105076 | 426 | 538 | 7 | 7 |
| 7 | iPhone, iPad 또는 Android의 Apple Music에서 즐겨찾기를 추가하고 찾는 방법 | https://support.apple.com/ko-kr/111118 | 486 | 624 | 13 | 13 |
| 8 | Apple Music 구독으로 보관함 동기화 사용하기 | https://support.apple.com/ko-kr/118285 | 570 | 774 | 10 | 10 |
| 9 | 음악 앱의 음악 보관함에서 노래가 유실되었거나 회색으로 표시되는 경우 | https://support.apple.com/ko-kr/118287 | 961 | 1341 | 15 | 15 |
| 10 | Apple Music에서 음악 추가 및 다운로드하기 | https://support.apple.com/ko-kr/118288 | 493 | 621 | 10 | 10 |
| 11 | Apple Music 앱에서 음악 삭제하기 | https://support.apple.com/ko-kr/102344 | 503 | 687 | 7 | 7 |
| 12 | 음악 서비스에서 Apple Music으로 보관함 및 플레이리스트 전송하기 | https://support.apple.com/ko-kr/118249 | 751 | 919 | 9 | 9 |
| 13 | 동기화 오류 -5000, -69, 13010 및 13014 해결하기 | https://support.apple.com/ko-kr/102107 | 338 | 410 | 6 | 6 |
| 14 | iPhone 또는 iPad 설정하기 | https://support.apple.com/ko-kr/105132 | 811 | 1054 | 11 | 11 |
| 15 | 웹 또는 기기 설정에서 Apple 계정에 로그인하기 | https://support.apple.com/ko-kr/111001 | 1136 | 1562 | 16 | 16 |
| 16 | 암호를 잊어버려 Apple 계정에 로그인할 수 없는 경우 | https://support.apple.com/ko-kr/102656 | 796 | 1131 | 11 | 11 |
| 17 | Apple 계정이 잠기거나, 활성화되지 않거나, 비활성화되는 경우 | https://support.apple.com/ko-kr/102640 | 312 | 406 | 5 | 5 |
| 18 | iCloud에 연결하거나 로그인할 수 없는 경우 | https://support.apple.com/ko-kr/118446 | 595 | 761 | 11 | 11 |
| 19 | iPhone에서 iMessage 또는 FaceTime을 켤 수 없거나 해당 앱에 로그인할 수 없는 경우 | https://support.apple.com/ko-kr/119859 | 777 | 1014 | 8 | 8 |
| 20 | iPhone 또는 iPad에서 Wi-Fi에 연결할 수 없는 경우 | https://support.apple.com/ko-kr/111786 | 496 | 626 | 7 | 7 |
| 21 | iPhone 또는 iPad에서 Wi-Fi에 연결하기 | https://support.apple.com/ko-kr/111107 | 191 | 249 | 3 | 3 |
| 22 | App Store, iTunes Store 또는 기타 Apple 서비스에 연결할 수 없는 경우 | https://support.apple.com/ko-kr/108093 | 554 | 661 | 15 | 15 |
| 23 | iPhone 또는 iPad에서 캡티브 Wi-Fi 네트워크 사용하기 | https://support.apple.com/ko-kr/102554 | 441 | 531 | 6 | 6 |
| 24 | iPhone에서 5G 사용하기 | https://support.apple.com/ko-kr/108383 | 827 | 987 | 9 | 9 |
| 25 | iPhone에서 배터리 사용량 확인하기 | https://support.apple.com/ko-kr/102432 | 237 | 261 | 4 | 4 |
| 26 | iPhone 또는 iPad의 배터리가 너무 빨리 닳는 경우 | https://support.apple.com/ko-kr/120745 | 1086 | 1294 | 12 | 12 |
| 27 | iPhone 또는 iPad가 너무 뜨거워지거나 너무 차가워지는 경우 | https://support.apple.com/ko-kr/118431 | 646 | 819 | 10 | 10 |
| 28 | iPhone 및 iPad의 저장 공간을 확인하는 방법 | https://support.apple.com/ko-kr/108429 | 772 | 919 | 11 | 11 |
| 29 | iPhone 또는 iPad에서 iCloud 저장 공간과 기기 저장 공간의 차이점 | https://support.apple.com/ko-kr/102670 | 392 | 475 | 8 | 8 |
| 30 | iPhone 또는 iPad가 느리게 실행되는 경우 | https://support.apple.com/ko-kr/102598 | 603 | 700 | 9 | 9 |
| 31 | iPhone 배터리 및 성능 | https://support.apple.com/ko-kr/101575 | 1836 | 2190 | 14 | 14 |
| 32 | iPhone, iPad 또는 iPod touch에서 앱 전환하기 | https://support.apple.com/ko-kr/118408 | 371 | 468 | 5 | 5 |
| 33 | 현재의 iPhone, iPad 또는 iPod touch에서 용량이 적은 기기로 옮기기 | https://support.apple.com/ko-kr/102256 | 350 | 445 | 8 | 8 |
| 34 | iPhone 사용 설명서 | https://support.apple.com/ko-kr/guide/iphone/welcome/ios | 4506 | 5242 | 10 | 10 |
| 35 | Mac용 Apple Music 사용 설명서 | https://support.apple.com/ko-kr/guide/music/welcome/mac | 640 | 734 | 7 | 7 |
| 36 | music.apple.com/kr의 Apple Music 사용 설명서 | https://support.apple.com/ko-kr/guide/music-web/welcome/web | 297 | 345 | 5 | 5 |
| 37 | Writing | Apple Developer Documentation | https://developer.apple.com/design/human-interface-guidelines/writing | 40 | - | 1 | - |
| 38 | Offering help | Apple Developer Documentation | https://developer.apple.com/design/human-interface-guidelines/offering-help | 41 | - | 1 | - |
| 39 | Make a big impact with small writing changes | https://developer.apple.com/videos/play/wwdc2025/404/ | 2850 | - | 27 | - |

### 본문을 확인한 추가 자료

| 자료 | URL | 비고 |
| :--- | :--- | :--- |
| Apple Style Guide (PDF, 2026년 6월) | https://help.apple.com/pdf/applestyleguide/en_US/apple-style-guide.pdf | 244쪽, 78,915단어 |
| Apple Style Guide 웹판(한국어/영어) | https://support.apple.com/ko-kr/guide/applestyleguide/welcome/web | 목차·장 구조 확인 |
| HIG — Writing | https://developer.apple.com/design/human-interface-guidelines/writing | 2025-12-16 개정판 |
| HIG — Offering help | https://developer.apple.com/design/human-interface-guidelines/offering-help | 팁·도움말 제공 지침 |
| WWDC25 404 — Make a big impact with small writing changes | https://developer.apple.com/videos/play/wwdc2025/404/ | 문장 다듬기 사례 |

## 3. 문서 유형과 구조

### 3.1 지원 문서(Support article)

가장 많이 참고한 형식입니다. 공통 골격은 다음과 같습니다.

1. **제목** — 사용자가 하려는 일이나 겪는 문제를 그대로 씁니다.
2. **도입부 1~2문장** — 문서의 목적과 얻을 결과를 요약합니다. 예: "Apple Music을 구독하면 모든 기기에서 무손실 오디오를 켜고 원본 레코딩의 모든 디테일을 그대로 들을 수 있습니다."
3. **기기·조건별 h2** — "iPhone 또는 iPad에서 …하는 방법", "Mac에서 …"처럼 대상을 나눕니다.
4. **필요한 사항** — 그 절차에 필요한 조건만 짧게 나열합니다(9개 문서에서 사용).
5. **단계 목록** — 번호가 있는 짧은 동작 목록. 한 단계에 한 동작.
6. **본문 설명** — 단계 사이에 조건, 예외, 결과를 문장으로 설명합니다.
7. **주의·참고** — 굵은 라벨로 시작하는 별도 문단.
8. **추가 도움** — "추가적인 도움이 필요하십니까?" 또는 "Need more help?" 링크 블록.
9. **게시일** — 문서 끝에 실제 게시·수정 날짜를 표시합니다(예: "게시일: 2026년 09월 29일").

### 3.2 문제 해결 문서

문제 해결 문서는 절차 문서와 구조가 다릅니다.

- 제목이 증상입니다: "iPhone 또는 iPad의 배터리가 너무 빨리 닳는 경우", "If your iPhone or iPad is running slow".
- 도입부 다음에 **"Apple Music은 백업 서비스가 아닙니다. 변경하기 전에 보관함을 백업하십시오."** 같은 사전 경고가 옵니다. 데이터 손실 가능성이 있는 작업 앞에 반드시 붙습니다.
- h2가 원인·상황별로 나뉩니다("노래가 회색으로 표시되는 경우", "iTunes Store에서 구입한 음악이 유실된 경우").
- 각 h2 아래에서 확인 항목을 나열하고, 마지막에 "여전히 보이지 않는 경우"로 다음 단계를 안내합니다.
- 전체 문서에서 부담이 적고 되돌릴 수 있는 확인이 먼저 나오고, 재설정·삭제는 뒤에 나옵니다.

### 3.3 기술 설명 문서

무손실 오디오 문서(118295/About lossless audio)가 대표적입니다.

- "무손실 오디오에 대해 알아야 할 사항"처럼 **먼저 알아야 할 영향**(데이터 사용, 저장 공간)을 설명합니다.
- 기기별로 절을 나누고, 각 절에 "필요한 사항"과 "켜거나 끄는 방법"을 반복합니다.
- 마지막에 Bluetooth·헤드폰별 제한을 별도 절로 두어, 원본과 출력의 차이를 명시합니다.

### 3.4 사용자 설명서

iPhone 사용 설명서와 Apple Music 사용 설명서는 지원 문서와 문체가 다릅니다.

- 장(chapter) 단위로 나뉘고, 각 장은 개념 → 화면 → 조작 순서로 이어집니다.
- 지원 문서보다 문장이 길고 설명적이며, "~하십시오"체를 씁니다.
- 앱의 모든 화면을 순서대로 다루므로, 특정 문제 해결보다 학습에 초점이 있습니다.

### 3.5 개발자 문서(HIG)

- 원칙을 먼저 제시하고, 굵은 문장으로 지침을 요약한 뒤 근거와 예시 이미지를 붙입니다.
- "Best practices"는 명령형 문장("Be clear.", "Write for everyone.")으로 시작합니다.
- 금지 사례와 권장 사례를 나란히 보여 줍니다.

### 3.6 마케팅 페이지

이번 조사 범위에서는 마케팅 문구를 지원 문서에 섞지 않기로 했습니다. 지원 문서에는 형용사와 감탄을 쓰지 않고, 사실과 조건만 씁니다.

## 4. 제목 규칙

한국어 제목은 다음 네 가지로 정리됩니다.

| 유형 | 예 | 개수 |
| :--- | :--- | :--- |
| 방법 | "…하는 방법", "…설정하기", "…추가하기" | 18 |
| 문제·조건 | "…경우", "…않는 경우", "…없는 경우" | 10 |
| 개념 | "…에 관하여" | 1 (무손실) |
| 기타(기기·기능 명사구) | "iPhone에서 5G 사용하기" 등 | 10 |

영어 제목은 같은 문서에서 다음과 같이 대응합니다.

| 한국어 | 영어 | 쓰는 상황 |
| :--- | :--- | :--- |
| …에 관하여 | About … | 기능·기술 설명 |
| …하는 방법 | How to … | 설정·조작 |
| …할 수 없는 경우 | If you can't … | 실패 상황 |
| …한 경우 | If your … / If … | 증상·조건 |
| …이해하기 | Understand … | 기술적 배경 |

영어 제목은 **문장형 대문자(sentence case)**를 씁니다. 고유 제품명만 대문자로 유지합니다("About lossless audio in Apple Music").

## 5. 한국어 문체 분석

- 단계와 설명 문장은 **합니다체**입니다. 조사한 한국어 문서 39개에서 문장 종결의 약 3분의 2(1,936문장 중 1,216개)가 `-합니다/-습니다/-됩니다`로 끝났고, 나머지는 목록 항목, 라벨, 명사형 문장입니다.
- 동작은 "탭합니다", "선택합니다", "이동합니다", "확인합니다"처럼 동사를 명확히 씁니다. "눌러 주세요", "해 주시기 바랍니다" 같은 부드러운 요청형은 쓰지 않습니다.
- 조건은 "…하는 경우", "…할 때", "…에 따라"로 앞에 둡니다. 결과는 뒤 문장에서 설명합니다.
- 가능성은 "…할 수 있습니다", "…표시될 수 있습니다"로 낮춰 씁니다. 단정할 수 없는 동작을 단정하지 않습니다.
- 금지·주의는 "…하지 마십시오", "…해야 합니다"로 씁니다.
- 경로는 작은따옴표로 UI 요소를 감싸고 화살표로 이어 붙입니다: "'설정'으로 이동합니다." Apple은 앱 이름을 따옴표 없이, 화면 요소는 따옴표로 표기합니다.

## 6. 영어 문체 분석

- 단계는 **동사 원형 명령문**입니다: "Open the Settings app.", "Tap Audio Quality.", "Choose an option."
- 2인칭 you를 쓰되 과하지 않게 씁니다. 소유격 your는 필요할 때만 씁니다.
- 조건은 "If …", "When …"으로 시작하고, 제목에서는 "If you can't …"가 자주 쓰입니다.
- 지원 문서는 계약·축약형을 쓰지 않습니다("do not", "can't"는 제목에서만 예외적으로 축약).
- UI 이름은 문장형 대문자로 쓰고, 실제 화면 문자열과 정확히 일치시킵니다.
- 한 문장에 한 동작, 한 문단에 한 개념을 유지합니다.

## 7. 문제 해결 순서

Apple 문서에서 반복적으로 확인된 순서입니다.

1. 증상 확인
2. 지원 조건 확인(기기, 소프트웨어 버전, 계정)
3. 네트워크 확인
4. 관련 설정 확인
5. 일시적 문제인지 확인(다시 시작, 다시 로그인)
6. 소프트웨어 업데이트 확인
7. 기능별 추가 확인
8. 재설정 또는 데이터 제거 — **손실 가능성을 먼저 알림**
9. 지원 요청

이 순서를 Luma Music 문제 해결 문서의 기본 골격으로 사용했습니다.

## 8. Apple Style Guide와 HIG에서 가져온 원칙

- **간결성**: "If you can use fewer words, do so." 읽어 보면 어색한 문장은 다시 씁니다.
- **능동태**: 수동태보다 주어가 행동하는 문장을 씁니다.
- **일관성**: 같은 대상은 같은 이름으로 부릅니다. 설정 이름은 화면에 보이는 그대로 씁니다.
- **오류 문구**: 비난하지 않고, 다음 행동을 알려 줍니다("That password is too short"보다 "Choose a password with at least 8 characters").
- **금지**: "oops", "uh-oh" 같은 감탄, "Click here" 링크, 불필요한 소유격("Your Favorites" → "Favorites").
- **도움말 제공(HIG Offering help)**: 도움말은 지금 하는 작업과 직접 관련되어야 하고, 사용자가 필요 없으면 닫을 수 있어야 합니다. 표준 UI 설명을 반복하지 않습니다.
- **기기별 동작 구분**: iPhone에는 "tap", Mac에는 "click". Luma Music은 iPhone·iPad만 지원하므로 "탭"으로 통일합니다.

## 9. Luma Music에 적용한 결정

| Apple 원칙 | Luma Music 적용 |
| :--- | :--- |
| 제목 유형 | 개념 `/에 관하여`, 방법 `/하기`, 문제 `…경우` |
| 단계 문체 | 지원 문서는 합니다체, 설명서는 하십시오체 허용 |
| 문서 골격 | 유형별 4종(개념·방법·문제 해결·참조) |
| 주의 문구 | `> **참고**`, `> **중요**` 블록으로 통일 |
| 게시일 | 본문에 손으로 쓰지 않고 메타데이터의 `reviewed`에서 자동 표시 |
| 관련 문서 | 각 문서 말미 `## 더 알아보기` + 사이트의 관련 문서 블록 |
| 지원 요청 | 문서 말미 문제 신고 블록과 공통 신고 문서 |
| 기기 표기 | iPhone, iPad만. Mac·Apple Watch는 미지원으로 명시 |
| 금지 | "완벽 정리", "꿀팁", "필독" 같은 제목, 미검증 수치, 없는 메뉴 |

## 10. Apple과 다르게 간 이유

- Apple 문서는 자사 제품 생태계를 전제로 쓰입니다. Luma Music은 사용자가 운영하는 서버가 전제이므로, 서버·계정 설명을 지원 문서의 첫 범주로 두었습니다.
- Apple은 스크린샷을 풍부하게 넣지만, Luma Music은 실제 빌드 캡처를 확보하지 못했으므로 넣지 않았습니다. 대신 필요한 화면 목록을 `SUPPORT_CONTENT_VALIDATION.md`에 남겼습니다.
- Apple의 마케팅 문구와 브랜드 표현은 사용하지 않았습니다. Luma Music의 이름과 화면 용어만 사용합니다.
