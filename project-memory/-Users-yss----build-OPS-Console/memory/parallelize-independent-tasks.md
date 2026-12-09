---
name: parallelize-independent-tasks
description: 계획 실행 중 서로 의존하지 않는 단계는 묻지 않고 병렬(별도 worktree 작업자)로 돌린다
metadata:
  node_type: memory
  type: feedback
  originSessionId: bf0853f5-c69b-4fa0-b829-0433a0709f21
  modified: 2026-12-09T01:38:03.353Z
---

계획을 실행할 때 서로의 결과를 쓰지 않는 단계(공유하는 건 이미 끝난 앞 단계뿐)는 사용자에게 묻지 않고 별도 worktree 작업자로 병렬 실행한 뒤 결과 커밋을 작업 브랜치로 가져온다. 의존 관계가 있는 단계는 순서대로.

**Why:** 2026-12-09 주간업무보고 대시보드 구현 중 사용자가 "병렬 작업 가능한가?" 묻고, 앞으로 알아서 하라고 승인("그럽시다"). 속도를 원한다.

**How to apply:** 계획 시작 시 Interfaces 블록으로 의존 그래프를 그려 독립 단계를 묶고, 작업자에게는 같은 파일을 만지지 말라고 범위를 못박는다. 시작할 때 "n·m단계는 병렬로 돌립니다" 한 줄만 알린다. 관련: [[new-version-means-new-menu]]
