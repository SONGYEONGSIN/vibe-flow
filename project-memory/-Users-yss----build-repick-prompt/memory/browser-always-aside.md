---
name: browser-always-aside
description: "브라우저 자동화는 무조건 Aside 브라우저로 — 연결 목록에서 \"AI Work\"로 잡힘"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 1dcf8fc9-b671-4681-9177-022b9db73a95
  modified: 2026-12-05T05:40:32.598Z
---

브라우저 작업(claude-in-chrome)은 항상 사용자의 Aside 브라우저로 한다. Figma 등 로그인 세션이 거기 있다.

**Why:** 사용자가 "브라우저는 무조건 aside로 하자"고 지정 (2026-12-05). 연결된 브라우저가 여러 개(Browser 1·2 macOS, Browser 3 Windows)라 임의 선택 시 로그인 안 된 브라우저로 갈 수 있음.

**How to apply:** 2026-12-05 switch_browser로 연결했을 때 이름이 "AI Work"로 표시됨. list_connected_browsers에서 "AI Work"를 select_browser로 고르고, 안 보이면 switch_browser를 띄워 Aside에서 Connect를 눌러 달라고 요청한다. 다른 브라우저를 임의로 고르지 않는다.

**로컬 HTML 파일 열기:** "파일 열어줘/실행해줘"는 `open -a Aside "<파일경로>"`로 파일을 Aside에서 직접 연다. 기본 브라우저로 여는 `open "<파일>"`도, 로컬 http 서버를 띄워 여는 방식도 쓰지 않는다 (2026-12-05 사용자 정정: "개발 서버 말고 해당 html로 열어 달라").
