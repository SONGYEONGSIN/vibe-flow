---
name: browser-use-aside
description: "User wants web pages opened with the Aside app, not Claude in Chrome"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 9fcfe2e1-fa94-41f1-b24f-803438fc7b5b
  modified: 2026-12-04T11:32:15.021Z
---

When a web page needs to be opened (Discord, Colab, etc.), use the Aside app (/Applications/Aside.app), not Claude in Chrome.

**Why:** On 2026-12-04 the user said "클로인크롬 열지말고" and "앞으로 무조건 aside로 열자" when I opened Discord via Claude in Chrome.

**How to apply:** Don't call mcp__claude-in-chrome__* tools. If a page needs to be opened, use Aside (e.g. `open -a Aside <url>`). Never enter passwords; if login is needed, ask the user to log in.
