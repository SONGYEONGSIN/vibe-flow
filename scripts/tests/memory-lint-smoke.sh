#!/bin/bash
# memory-lint.sh 스모크 — fixture 기반 RED/GREEN (brainstorm 20260718 llm-wiki ingest/lint)
# FAIL 축(dead 링크/200줄 cap/hook 규칙 형식)은 exit 1, WARN 축([[미해결]]/고아 leaf)은 exit 0 유지.
# 실행: bash scripts/tests/memory-lint-smoke.sh
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
LINT="$REPO_ROOT/core/skills/learn/scripts/memory-lint.sh"
PASS=0; FAIL=0
assert_exit() {
  if [ "$3" = "$2" ]; then echo "  ✓ $1 (exit $2)"; PASS=$((PASS+1));
  else echo "  ✗ $1 (expected $2, got $3)"; FAIL=$((FAIL+1)); fi
}
assert_out() { # label, pattern, output
  if echo "$3" | grep -qF "$2"; then echo "  ✓ $1"; PASS=$((PASS+1));
  else echo "  ✗ $1 ('$2' 미출현)"; FAIL=$((FAIL+1)); fi
}

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

make_clean() { # 정상 fixture: 인덱스 + 등재된 leaf + 유효 hook 규칙
  local d="$1"; mkdir -p "$d"
  printf '# Index\n- [leaf](leaf.md) — hook\n- patterns.md 참조\n' > "$d/MEMORY.md"
  printf '# leaf\n' > "$d/leaf.md"
  printf '# patterns\n\n## Hook 규칙\n\n금지[2026-07-01]: yarn install\n체크: console.log(\n' > "$d/patterns.md"
}

echo "Test L1: clean fixture → exit 0"
make_clean "$TMP/ok"
bash "$LINT" "$TMP/ok" >/dev/null 2>&1; assert_exit "clean-exit0" "0" "$?"

echo "Test L2: 인덱스 dead markdown 링크 → exit 1"
make_clean "$TMP/dead"
printf -- '- [ghost](ghost.md) — 없는 파일\n' >> "$TMP/dead/MEMORY.md"
bash "$LINT" "$TMP/dead" >/dev/null 2>&1; assert_exit "dead-link-exit1" "1" "$?"

echo "Test L3: MEMORY.md 200줄 cap 초과 → exit 1"
make_clean "$TMP/cap"
for i in $(seq 1 205); do echo "- line $i"; done >> "$TMP/cap/MEMORY.md"
bash "$LINT" "$TMP/cap" >/dev/null 2>&1; assert_exit "cap-exit1" "1" "$?"

echo "Test L4: hook 규칙 형식 위반(금지 bracket 날짜 malformed) → exit 1"
make_clean "$TMP/badrule"
printf '금지[26-7]: rm -rf\n' >> "$TMP/badrule/patterns.md"
bash "$LINT" "$TMP/badrule" >/dev/null 2>&1; assert_exit "bad-rule-exit1" "1" "$?"

echo "Test L4b: legacy 무날짜 '금지: ' 는 유효 형식 → exit 0 (patterns.md 문서화된 형식)"
make_clean "$TMP/legacyrule"
printf '금지: process.env.SECRET\n' >> "$TMP/legacyrule/patterns.md"
bash "$LINT" "$TMP/legacyrule" >/dev/null 2>&1; assert_exit "legacy-rule-exit0" "0" "$?"

echo "Test L4c: 코드 펜스 내부의 형식 예시는 lint 제외 → exit 0"
make_clean "$TMP/fenced"
printf '\n## 형식\n\n```\n금지[bad]: <pattern> 예시\n```\n' >> "$TMP/fenced/patterns.md"
bash "$LINT" "$TMP/fenced" >/dev/null 2>&1; assert_exit "fenced-doc-exit0" "0" "$?"

echo "Test L5: [[미해결]] 링크 → WARN 만 (exit 0 + 메시지)"
make_clean "$TMP/wiki"
printf '[[future-topic]] 관련\n' >> "$TMP/wiki/leaf.md"
OUT5="$(bash "$LINT" "$TMP/wiki" 2>&1)"; assert_exit "unresolved-wikilink-exit0" "0" "$?"
assert_out "unresolved-wikilink-warn" "future-topic" "$OUT5"

echo "Test L6: 고아 leaf(인덱스 미등재) → WARN 만 (exit 0 + 메시지)"
make_clean "$TMP/orphan"
printf '# stray\n' > "$TMP/orphan/stray-note.md"
OUT6="$(bash "$LINT" "$TMP/orphan" 2>&1)"; assert_exit "orphan-leaf-exit0" "0" "$?"
assert_out "orphan-leaf-warn" "stray-note.md" "$OUT6"

echo "Test L7: 디렉토리 없음 → exit 2"
bash "$LINT" "$TMP/nodir" >/dev/null 2>&1; assert_exit "missing-dir-exit2" "2" "$?"

echo "Test L8: 실 repo .claude/memory — FAIL 축 clean (live 게이트)"
bash "$LINT" "$REPO_ROOT/.claude/memory" >/dev/null 2>&1; assert_exit "live-repo-exit0" "0" "$?"

echo "Test L9: 인덱스 바이트 cap — 줄 수만 재는 cap 은 비대를 놓친다 (F-AC05)"
# 실측(2026-08-26): MEMORY.md 가 139줄(200줄 cap 통과)인데 **64KB**, 최장 줄 3,550자였다.
# cap 이 막으려던 것은 "컨텍스트 윈도우 손실"(karpathy §5)인데 줄 수는 그 대리 지표로
# 실패한다 — 한 줄에 서사를 쓰면 줄 수는 그대로고 바이트만 폭증한다.
BIG="$TMP/bigbytes"; make_clean "$BIG"
python3 -c "
import sys
p=sys.argv[1]
open(p,'a').write('- ' + 'x'*40000 + '\n')" "$BIG/MEMORY.md"
out9=$(bash "$LINT" "$BIG" 2>&1); rc9=$?
assert_exit "byte-cap-exit1" "1" "$rc9"
assert_out "byte-cap-사유" "cap" "$out9"

echo "Test L10: 정상 크기는 통과 (과차단 아님)"
OKD="$TMP/okbytes"; make_clean "$OKD"
bash "$LINT" "$OKD" >/dev/null 2>&1; assert_exit "byte-ok-exit0" "0" "$?"

echo "Test L11: 하위 디렉토리(brainstorms/) 산문 속 '[[name]]' 은 스코프 밖 — WARN 오탐 아님 (F-R15)"
# 고아 leaf 검사(:41)는 brainstorms/ 등 하위 디렉토리를 명시적으로 제외(비재귀, 주석:
# "하위 디렉토리는 제외 — 개별 미등재가 정책"). [[name]] 미해결 검사(:68)는 grep -r 로
# 재귀 스캔해 같은 스코프 원칙을 어기고, brainstorms/ 문서가 형식을 설명하려 적은
# 리터럴 '[[name]]' 예시까지 "미해결 wikilink" 로 오탐한다.
mkdir -p "$TMP/scope/brainstorms"
make_clean "$TMP/scope"
printf '형식 예시: `[[name]]` 는 위키링크 관습이다.\n' > "$TMP/scope/brainstorms/20260101-spec.md"
OUT11="$(bash "$LINT" "$TMP/scope" 2>&1)"; rc11=$?
assert_exit "subdir-prose-exit0" "0" "$rc11"
if echo "$OUT11" | grep -q '\[\[name\]\] 미해결'; then
  echo "  ✗ subdir-prose-no-false-warn ('[[name]] 미해결' 오탐 발생)"; FAIL=$((FAIL+1))
else
  echo "  ✓ subdir-prose-no-false-warn"; PASS=$((PASS+1))
fi

echo ""; echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
