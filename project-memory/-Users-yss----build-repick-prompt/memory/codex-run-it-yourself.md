---
name: codex-run-it-yourself
description: "Codex와 협업"은 Orca 분할 터미널의 Codex에 Claude가 직접 지시를 보내는 것 — codex exec 백그라운드 아님, 사용자에게 입력 떠넘기지 말 것
metadata:
  type: feedback
---

Codex와 협업할 때는 **Orca 분할 터미널에 떠 있는 Codex**에 Claude가 직접 지시를 보낸다. 사용자가 그 창에서 진행 과정을 볼 수 있어야 한다. `codex exec` 백그라운드 실행은 쓰지 않는다(창에 안 보임). 사용자에게 "Codex에 이 명령을 입력하세요"라고 넘기지도 않는다.

**Why:** 2026-12-06 사용자: "너가 지시하고 코덱스랑 같이 진행하라는거지", 이후 백그라운드 codex exec로 했더니 "앞으로는 분할 터미널 codex에서 하자".
**How to apply:**
- `orca terminal list`로 현재 워크트리의 Codex 터미널 핸들(term_…)을 찾는다(preview에 "OpenAI Codex"/GPT 상태줄).
- 지시는 파일로 쓰고 `orca orchestration send --to <term_handle> --subject "…" --body-file <file>`로 보낸다. 다른 에이전트 입력창에 `terminal send`로 직접 타이핑하지 않는다(Orca 안내).
- 결과는 지정 파일로 받고, 진행은 `orca terminal read --terminal <handle> --screen`으로 확인.
