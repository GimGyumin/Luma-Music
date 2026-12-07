---
title: Luma Music 지원 문서 템플릿
owner: Luma Music 문서
reviewed: 2026-12-07
status: internal
---

# 지원 문서 템플릿

새 문서를 만들 때 아래 front matter와 골격을 복사해 채웁니다. 문서 유형에 맞는 골격 하나만 사용하고, 필요 없는 절은 삭제합니다.

## 1. Front matter

```yaml
---
id: SU-0000                 # 문서 ID (규칙은 아래)
title: 문서 제목           # 제목 규칙: …에 관하여 / …하기 / …경우
category: playback          # getting-started | servers | library | playback | audio |
                            # lyrics-artwork | downloads | performance | privacy |
                            # integrations | accessibility | troubleshooting | manual
type: task                  # concept | task | troubleshooting | reference
order: 1                    # 같은 범주 안의 정렬 순서
summary: 한 문장 요약. 목록과 검색 결과에 표시됩니다.
keywords: [키워드, 검색어, 다섯 개 이내]
applies_to: Luma Music 1.0 (빌드 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07      # 실제로 확인한 날짜. 만들지 말 것.
status: published           # published | draft | review
popular: true               # 지원 홈의 인기 항목에 올릴 때만
related: [slug-a, slug-b]   # 같은 언어의 문서 slug 3~4개
---
```

### 문서 ID 규칙

| 접두어 | 범주 |
| :--- | :--- |
| `SU-1xxx` | 시작하기 |
| `SU-2xxx` | 계정 및 서버 |
| `SU-3xxx` | 보관함 |
| `SU-4xxx` | 음악 재생 |
| `SU-5xxx` | 오디오 품질 |
| `SU-6xxx` | 가사 및 앨범 사진 |
| `SU-7xxx` | 다운로드 및 저장 공간 |
| `SU-8xxx` | 배터리 및 성능 |
| `SU-9xxx` | 개인정보 및 손쉬운 사용 |
| `SU-Axxx` | Siri·위젯 |
| `TS-xxxx` | 문제 해결 |
| `MAN-xx` | 사용자 설명서 장 |

번호는 한 번 정하면 재사용하지 않습니다. 문서를 삭제해도 번호를 다른 문서에 주지 않습니다.

## 2. 개념 문서 골격

```markdown
---
(front matter)
---

한두 문장으로 이 기능이 무엇이고 어떤 상황에서 쓰는지 씁니다.

## 무엇인가

정의와 동작 원리를 사용자 관점에서 설명합니다.

## 어떻게 동작하는가

단계나 처리 순서를 설명합니다. 내부 구현은 사용자가 알아야 할 만큼만 씁니다.

## 조건과 제한

| 조건 | 동작 |
| :--- | :--- |
| … | … |

## 설정 방법

1. 앱을 엽니다.
2. …

## 성능과 데이터

영향을 미치는 요소를 씁니다. 수치는 확인된 것만.

## 더 알아보기

- [관련 문서](slug.md)
```

## 3. 방법 문서 골격

```markdown
---
(front matter)
---

한두 문장으로 목적을 씁니다.

## 필요한 사항

- …

## 제목

1. 첫 동작을 씁니다.
2. 다음 동작을 씁니다.

## 동작과 제한

결과, 예외, 적용 시점을 설명합니다.

## 더 알아보기

- [관련 문서](slug.md)
```

## 4. 문제 해결 문서 골격

```markdown
---
(front matter)
---

증상과 이 문서가 다루는 범위를 씁니다.

## 시작하기 전에

- 확인할 기본 조건
- 이 단계는 되돌릴 것이 없다는 점

## 먼저 다음 단계 시도하기

1. 가장 부담이 적은 확인
2. 그다음 확인

## 증상에 따른 추가 확인

### 증상 A

- …

### 증상 B

- …

## 그래도 해결되지 않는 경우

- 무엇을 기록해 신고할지
- 관련 문서 링크

## 더 알아보기

- [관련 문서](slug.md)
```

## 5. 참조 문서 골격

```markdown
---
(front matter)
---

이 표가 무엇을 정리한 것인지 씁니다.

| 항목 | 기준 | 비고 |
| :--- | :--- | :--- |
| … | … | … |

## 더 알아보기
```

## 6. 영어 문서

같은 파일 이름으로 `docs/support/en/`에 만들고, front matter의 `id`를 동일하게 둡니다.

- 제목: "About …", "How to …", "If …", "Understand …"
- 단계: "Open the Luma Music app."처럼 동사 원형으로 시작
- `summary`도 영어로 새로 씁니다. 기계 번역 금지.

## 7. 작성 후 확인

1. `python3 scripts/build_support_site.py` 실행 — HTML, 검색 색인, 매니페스트, 허브가 갱신됩니다.
2. `python3 scripts/check_support_site.py` 실행 — 링크·언어 대응·접근성·메타데이터 검사.
3. `manifest.json`에서 새 문서의 `url`이 열리는지 확인.
4. 같은 `id`의 반대 언어 문서가 있는지 확인.
5. `SUPPORT_CONTENT_INVENTORY.md`의 표에 한 줄 추가.
