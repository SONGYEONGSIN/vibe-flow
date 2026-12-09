---
name: hyperframes-desktop-app
description: "For HyperFrames work, hand off/preview in the installed HyperFrames desktop app, not the browser Studio preview"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 0b67616b-e65f-4c57-9d6d-9d58adf132f6
  modified: 2026-12-01T12:38:31.862Z
---

HyperFrames 미리보기·편집은 데스크탑에 설치된 HyperFrames 앱으로 진행한다 (`npx hyperframes preview --stop` 후 `npx hyperframes open <project>`). 브라우저 Studio(`preview --background`)는 띄우지 않는다.

**Why:** 사용자가 2026-12-01 코치 릴스 작업 중 "hyperframes 작업 관련해서는 데스크탑에 설치된 앱으로 진행하면 돼"라고 지시.

**How to apply:** 렌더 전 확인 단계나 편집 핸드오프 때 바로 `hyperframes open`. 앱에서 돌아온 뒤 다음 수정 전엔 `npx hyperframes catch-up`으로 사용자가 바꾼 내용부터 확인. 프로젝트 안에서는 `npx --yes hyperframes@<pinned>`로 실행(로컬 package.json 이름이 hyperframes라 bare npx가 실패함). 앱이 열리면 컴포지션 태그에 `data-hf-id`를 붙이는데 정상 동작이다.
