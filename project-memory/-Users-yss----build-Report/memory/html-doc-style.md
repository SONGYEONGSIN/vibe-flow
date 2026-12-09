---
name: html-doc-style
description: 업무용 HTML 설명서·체크리스트는 「수시 문서등록시스템 테스트·운영 체크리스트 v0.14」 밝은 유리 톤으로 통일
metadata:
  node_type: memory
  type: feedback
  originSessionId: f835126a-fad4-44d4-98e9-9581cde3f8f5
  modified: 2026-12-09T02:52:28.149Z
---

업무용 HTML 자료(설명서, 체크리스트, 영상형 안내)를 만들 때는 사용자가 예전에 만든 `~/Downloads/수시 문서등록시스템 테스트·운영 체크리스트_v0.14.html`의 디자인을 기준으로 맞춘다. 이 파일은 gemini-frontend-design 스킬과 Atmospheric Glass DESIGN.md로 만들었다.

**Why:** 2026-12-09 PIMS 기본데이터 업로드 설명 HTML을 Atmospheric Glass 원본처럼 어두운 그라데이션으로 만들었더니, 사용자가 "동일한 스킬로 만들었던 파일"이라며 이 v0.14 파일을 제시했다. 같은 스킬을 쓰더라도 사용자가 원하는 톤은 v0.14에서 밝고 차분하게 낮춘 버전이다.

**How to apply:**
- 바탕: #eef2f6, 옅은 하늘빛 번짐
- 카드: 흰 반투명 유리 rgba(255,255,255,.7), blur 20px
- 강조색: 파란색 #1d5fbf 하나만. 확인이 필요한 항목은 주황 경고색
- 목차·장면 목록 칸: 어두운 #201e1b
- 글꼴: Paperlogy(jsdelivr projectnoonnu), 대체 글꼴 Pretendard
- 글자 크기: 20/16/14 세 단계, h1은 32px
- 상단 막대: 로고 마크 + 이름 + "/ 범위" + 오른쪽 버튼, 주 버튼은 검정 #0f172a
- 처음 만들 때부터 v0.14의 CSS 토큰을 그대로 가져다 쓴다.
- 관련: [[work-docs-style]]
