---
name: no-unrequested-paid-generators
description: 사용자 프롬프트에 적힌 것 외에는 임의로 진행 금지 — 지정 안 된 도구(Higgsfield 등)·작업 선택 금지
metadata:
  node_type: memory
  type: feedback
  originSessionId: 1dcf8fc9-b671-4681-9177-022b9db73a95
  modified: 2026-12-06T01:48:48.690Z
---

사용자가 프롬프트에 쓴 내용만 수행한다. 적혀 있지 않은 도구 선택, 작업 해석, 추가 단계는 임의로 하지 않는다. 모호하면 실행 전에 묻는다. 특히 크레딧·외부 계정을 쓰는 생성 서비스(Higgsfield 등)는 사용자가 이름을 댔을 때만 쓴다.

**Why:** 2026-12-06, codex-brief.md(이미지는 Codex 담당)를 연 상태에서 "하나 만들어보자"를 이미지 생성으로 넘겨짚고 Higgsfield를 호출함. 사용자: "나는 힉스필드로 만들라고 한적 없는데?" → "프롬프트 내용 외에는 임의대로 진행하지마세요".
**How to apply:** 요청이 짧거나 대상이 불분명하면 무엇을 어떤 도구로 할지 확인 후 진행. 기존 분담(예: 이미지는 Codex)을 바꾸지 않는다.
