#!/bin/bash
# core/skills/auto-build/scripts/queue.sh 단위 테스트
# 실행: bash scripts/tests/queue-tests.sh

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
QUEUE="$REPO_ROOT/core/skills/auto-build/scripts/queue.sh"

PASS=0
FAIL=0

assert_contains() {
  local name="$1" pattern="$2" actual="$3"
  if echo "$actual" | grep -qE "$pattern"; then
    echo "  ✓ $name"
    PASS=$((PASS + 1))
  else
    echo "  ✗ $name"
    echo "    pattern: '$pattern'"
    echo "    actual:  '$actual'"
    FAIL=$((FAIL + 1))
  fi
}

assert_jq_valid() {
  local name="$1" line="$2"
  if echo "$line" | jq empty 2>/dev/null; then
    echo "  ✓ $name (jq empty)"
    PASS=$((PASS + 1))
  else
    echo "  ✗ $name (jq empty)"
    echo "    line: '$line'"
    FAIL=$((FAIL + 1))
  fi
}

assert_jq_eq() {
  local name="$1" expr="$2" expected="$3" line="$4"
  local actual
  actual=$(echo "$line" | jq -r "$expr" 2>/dev/null || echo "")
  if [ "$actual" = "$expected" ]; then
    echo "  ✓ $name"
    PASS=$((PASS + 1))
  else
    echo "  ✗ $name (expected '$expected', got '$actual')"
    FAIL=$((FAIL + 1))
  fi
}

setup_fixture() {
  TMP=$(mktemp -d)
  export QUEUE_STORE="$TMP/auto-build-queue.jsonl"
  export QUEUE_LOCK_DIR="$TMP/.lock"
  # Phase 3.1 PR-C1: FIRINGS_STORE 격리 — 실 production 경로의 cap 누적이
  # 회귀 테스트 차단하는 것 방지 (run-queue.sh MAX_FIRINGS_PER_DAY 기본 2)
  export FIRINGS_STORE="$TMP/auto-build-firings.jsonl"
}

teardown() {
  rm -rf "$TMP"
  unset QUEUE_STORE QUEUE_LOCK_DIR FIRINGS_STORE
}

# ── Test 1: add — entry 1개 append ──────────────────────────
echo "Test 1: add 1 entry"
setup_fixture
bash "$QUEUE" add "test task body"
LINE=$(head -1 "$QUEUE_STORE" 2>/dev/null || echo "")
assert_jq_valid "1.1 jq empty" "$LINE"
assert_jq_eq "1.2 task field" '.task' "test task body" "$LINE"
assert_jq_eq "1.3 status=queued" '.status' "queued" "$LINE"
assert_contains "1.4 id present" '"id":"[0-9]{8}T[0-9]{6}Z-[a-f0-9]{4}"' "$LINE"
assert_contains "1.5 created_ts ISO 8601" '"created_ts":"[0-9]{4}-[0-9]{2}-[0-9]{2}T' "$LINE"
teardown

# ── Test 2: list — queued entry 표시 ────────────────────────
echo "Test 2: list shows queued entries"
setup_fixture
bash "$QUEUE" add "task one"
sleep 1
bash "$QUEUE" add "task two"
OUT=$(bash "$QUEUE" list)
assert_contains "2.1 task one 포함" "task one" "$OUT"
assert_contains "2.2 task two 포함" "task two" "$OUT"
assert_contains "2.3 status queued 표시" "queued" "$OUT"
# fold: status_update 없으면 모두 queued
LINE_COUNT=$(echo "$OUT" | grep -E "queued" | wc -l | tr -d ' ')
if [ "$LINE_COUNT" -ge 2 ]; then
  echo "  ✓ 2.4 list shows 2+ queued entries"
  PASS=$((PASS + 1))
else
  echo "  ✗ 2.4 expected ≥2 queued, got $LINE_COUNT"
  FAIL=$((FAIL + 1))
fi
teardown

# ── Test 3: remove — status_update aborted ──────────────────
echo "Test 3: remove marks status_update aborted"
setup_fixture
bash "$QUEUE" add "task to remove"
ID=$(head -1 "$QUEUE_STORE" | jq -r '.id')
bash "$QUEUE" remove "$ID"
# status_update 라인 확인
UPDATE_LINE=$(tail -1 "$QUEUE_STORE")
assert_jq_valid "3.1 status_update jq empty" "$UPDATE_LINE"
assert_jq_eq "3.2 op=status_update" '.op' "status_update" "$UPDATE_LINE"
assert_jq_eq "3.3 new_status=aborted" '.new_status' "aborted" "$UPDATE_LINE"
assert_jq_eq "3.4 id 일치" '.id' "$ID" "$UPDATE_LINE"
# list (기본)에서 aborted entry는 표시 안 됨
OUT=$(bash "$QUEUE" list)
if ! echo "$OUT" | grep -q "task to remove"; then
  echo "  ✓ 3.5 aborted entry hidden in default list"
  PASS=$((PASS + 1))
else
  echo "  ✗ 3.5 aborted entry shown in default list"
  FAIL=$((FAIL + 1))
fi
teardown

# ── Test 4: clear — 모든 queued → aborted ───────────────────
echo "Test 4: clear marks all queued as aborted"
setup_fixture
bash "$QUEUE" add "a"
sleep 1
bash "$QUEUE" add "b"
sleep 1
bash "$QUEUE" add "c"
bash "$QUEUE" clear
# 3 status_update 라인 추가됨
UPDATE_COUNT=$(grep '"op":"status_update"' "$QUEUE_STORE" | wc -l | tr -d ' ')
if [ "$UPDATE_COUNT" = "3" ]; then
  echo "  ✓ 4.1 3 status_update lines appended"
  PASS=$((PASS + 1))
else
  echo "  ✗ 4.1 expected 3 status_update, got $UPDATE_COUNT"
  FAIL=$((FAIL + 1))
fi
# list 기본은 비어 있음
OUT=$(bash "$QUEUE" list)
QUEUED_COUNT=$(echo "$OUT" | grep -E "queued" | wc -l | tr -d ' ')
if [ "$QUEUED_COUNT" = "0" ]; then
  echo "  ✓ 4.2 default list empty after clear"
  PASS=$((PASS + 1))
else
  echo "  ✗ 4.2 expected 0 queued, got $QUEUED_COUNT"
  FAIL=$((FAIL + 1))
fi
teardown

# ── Test 5: stale lock 자동 회수 (SIGKILL 시뮬레이션) ────────
echo "Test 5: stale lock auto-recovery"
setup_fixture
# 가짜 lockdir + 죽은 PID (대형 PID = 거의 확실히 미존재) 시뮬레이션
mkdir -p "$QUEUE_LOCK_DIR"
echo "99999999" > "$QUEUE_LOCK_DIR/pid"
# add 호출 — stale 회수 후 성공해야
if bash "$QUEUE" add "after stale" >/dev/null 2>&1; then
  LINE=$(head -1 "$QUEUE_STORE")
  assert_jq_eq "5.1 add 성공 (stale 회수)" '.task' "after stale" "$LINE"
else
  echo "  ✗ 5.1 add 실패 (stale 미회수)"
  FAIL=$((FAIL + 1))
fi
# lockdir 정상 해제
if [ ! -d "$QUEUE_LOCK_DIR" ]; then
  echo "  ✓ 5.2 lockdir 해제 완료"
  PASS=$((PASS + 1))
else
  echo "  ✗ 5.2 lockdir 잔존"
  FAIL=$((FAIL + 1))
fi
teardown

# ── Test 5b: 비원자 mkdir(uutils) 하 병렬 next 가 같은 entry 를 중복 pop 하지 않음 (#312) ──
# ubuntu-26.04 의 uutils mkdir 은 경쟁 시 둘 다 성공을 반환한다 — 항상 성공하는 shim 으로 재현.
echo "Test 5b: parallel next under non-atomic mkdir"
setup_fixture
SHIM="$TMP/shim"; mkdir -p "$SHIM"; REAL_MKDIR="$(command -v mkdir)"
printf '#!/bin/bash\nexec "%s" -p "$@"\n' "$REAL_MKDIR" > "$SHIM/mkdir"; chmod +x "$SHIM/mkdir"
for t in a b c; do bash "$QUEUE" add "task $t" >/dev/null; done
for i in 1 2 3 4 5 6; do ( PATH="$SHIM:$PATH" bash "$QUEUE" next > "$TMP/pop.$i" 2>/dev/null ) & done
wait
POPPED=$(cat "$TMP"/pop.* | grep -v '^$' | wc -l | tr -d ' ')
UNIQ=$(cat "$TMP"/pop.* | grep -v '^$' | sort -u | wc -l | tr -d ' ')
if [ "$POPPED" = "3" ] && [ "$UNIQ" = "3" ]; then
  echo "  ✓ 5b.1 6-way 병렬 next → 3건 유니크 pop (중복 없음)"
  PASS=$((PASS + 1))
else
  echo "  ✗ 5b.1 popped=$POPPED uniq=$UNIQ (want 3/3, lock 이 mkdir 원자성에 의존)"
  FAIL=$((FAIL + 1))
fi
teardown

# ── Test 6: next — queued 첫 entry pop + running 마킹 ──────
echo "Test 6: next pops first queued entry"
setup_fixture
bash "$QUEUE" add "first task" >/dev/null
sleep 1
bash "$QUEUE" add "second task" >/dev/null
NEXT_ID=$(bash "$QUEUE" next)
FIRST_ID=$(head -1 "$QUEUE_STORE" | jq -r '.id')
if [ "$NEXT_ID" = "$FIRST_ID" ]; then
  echo "  ✓ 6.1 next returns first queued id"
  PASS=$((PASS + 1))
else
  echo "  ✗ 6.1 expected $FIRST_ID, got $NEXT_ID"
  FAIL=$((FAIL + 1))
fi
LAST=$(tail -1 "$QUEUE_STORE")
assert_jq_eq "6.2 status_update running 라인 append" '.new_status' "running" "$LAST"
assert_jq_eq "6.3 id 일치" '.id' "$NEXT_ID" "$LAST"
# 빈 queue: 모든 queued → running 후, next 호출 시 empty + exit 0
bash "$QUEUE" next >/dev/null
EMPTY=$(bash "$QUEUE" next)
if [ -z "$EMPTY" ]; then
  echo "  ✓ 6.4 empty queue: next returns empty"
  PASS=$((PASS + 1))
else
  echo "  ✗ 6.4 expected empty, got '$EMPTY'"
  FAIL=$((FAIL + 1))
fi
teardown

# ── Test 7: run-queue DRYRUN=1 → 1 entry done ──────────────
RUN_QUEUE="$REPO_ROOT/core/skills/auto-build/scripts/run-queue.sh"
echo "Test 7: run-queue DRYRUN done"
setup_fixture
bash "$QUEUE" add "dryrun task" >/dev/null
AUTO_BUILD_QUEUE_DRYRUN=1 QUEUE_STORE="$QUEUE_STORE" QUEUE_LOCK_DIR="$QUEUE_LOCK_DIR" \
  bash "$RUN_QUEUE" >/dev/null 2>&1
# entry id의 최종 status는 done
ALL=$(bash "$QUEUE" list --all)
if echo "$ALL" | grep -q "done.*dryrun task"; then
  echo "  ✓ 7.1 entry status done (DRYRUN)"
  PASS=$((PASS + 1))
else
  echo "  ✗ 7.1 done 상태 미반영"
  echo "    list --all: $ALL"
  FAIL=$((FAIL + 1))
fi
teardown

# ── Test 8: max cycle cap (4 add, MAX=3, 1 queued 잔존) ────
echo "Test 8: max cycle cap"
setup_fixture
bash "$QUEUE" add "a" >/dev/null; sleep 1
bash "$QUEUE" add "b" >/dev/null; sleep 1
bash "$QUEUE" add "c" >/dev/null; sleep 1
bash "$QUEUE" add "d" >/dev/null
AUTO_BUILD_QUEUE_DRYRUN=1 AUTO_BUILD_QUEUE_MAX_CYCLES=3 \
  QUEUE_STORE="$QUEUE_STORE" QUEUE_LOCK_DIR="$QUEUE_LOCK_DIR" \
  bash "$RUN_QUEUE" >/dev/null 2>&1
ALL=$(bash "$QUEUE" list --all)
DONE_COUNT=$(echo "$ALL" | grep -cE "done" || true)
QUEUED_REMAIN=$(bash "$QUEUE" list | wc -l | tr -d ' ')
if [ "$DONE_COUNT" -eq 3 ] && [ "$QUEUED_REMAIN" -eq 1 ]; then
  echo "  ✓ 8.1 3 done + 1 queued remaining"
  PASS=$((PASS + 1))
else
  echo "  ✗ 8.1 expected 3 done + 1 queued, got $DONE_COUNT done + $QUEUED_REMAIN queued"
  echo "    list --all: $ALL"
  FAIL=$((FAIL + 1))
fi
teardown

# ── Test 9: cycle abort 즉시 종료 ──────────────────────────
echo "Test 9: cycle abort → 즉시 종료"
setup_fixture
bash "$QUEUE" add "first will abort" >/dev/null; sleep 1
bash "$QUEUE" add "second should remain queued" >/dev/null
AUTO_BUILD_QUEUE_DRYRUN=1 AUTO_BUILD_QUEUE_DRYRUN_FAIL=1 \
  QUEUE_STORE="$QUEUE_STORE" QUEUE_LOCK_DIR="$QUEUE_LOCK_DIR" \
  bash "$RUN_QUEUE" >/dev/null 2>&1
ALL=$(bash "$QUEUE" list --all)
ABORTED=$(echo "$ALL" | grep -cE "aborted" || true)
QUEUED_REMAIN=$(bash "$QUEUE" list | wc -l | tr -d ' ')
if [ "$ABORTED" -eq 1 ] && [ "$QUEUED_REMAIN" -eq 1 ]; then
  echo "  ✓ 9.1 1 aborted + 1 queued remaining (abort halt)"
  PASS=$((PASS + 1))
else
  echo "  ✗ 9.1 expected 1 aborted + 1 queued, got $ABORTED aborted + $QUEUED_REMAIN queued"
  echo "    list --all: $ALL"
  FAIL=$((FAIL + 1))
fi
teardown

# ── Test 10: DRYRUN=0 (미설정) → entry 보존 + exit 1 ────────
echo "Test 10: DRYRUN=0 — entry 보존 (소실 방지)"
setup_fixture
bash "$QUEUE" add "must not be aborted" >/dev/null
# DRYRUN 미설정 + 실 trigger 미구현 → exit 1 + entry는 running 그대로
QUEUE_STORE="$QUEUE_STORE" QUEUE_LOCK_DIR="$QUEUE_LOCK_DIR" \
  bash "$RUN_QUEUE" >/dev/null 2>&1
EXIT_CODE=$?
if [ "$EXIT_CODE" -eq 1 ]; then
  echo "  ✓ 10.1 exit 1 (실 trigger 미구현 신호)"
  PASS=$((PASS + 1))
else
  echo "  ✗ 10.1 expected exit 1, got $EXIT_CODE"
  FAIL=$((FAIL + 1))
fi
# entry status는 running (aborted 아님)
ALL=$(bash "$QUEUE" list --all)
if echo "$ALL" | grep -q "running.*must not be aborted"; then
  echo "  ✓ 10.2 entry running 보존 (aborted 회피)"
  PASS=$((PASS + 1))
else
  echo "  ✗ 10.2 entry aborted 마킹 발생 (소실)"
  echo "    list --all: $ALL"
  FAIL=$((FAIL + 1))
fi
teardown

# ── 결과 ───────────────────────────────────────────────────
# F-Z05: run-cloud.sh 는 entry 를 running 으로 표시하고 "이제 네가 P0~P5 를 하라"는
# 안내문만 stderr 로 내고 exit 0 한다. 그 인계가 이뤄지지 않으면 entry 는 running 에
# 영구 잔류하고, running 은 queued 도 done 도 아니라 다음 firing 이 다시 집지도 않는다
# — 작업이 큐에서 조용히 증발한다(2026-08-18 실측: 21:10:13Z 이후 계속 running).
echo "Test Q-R: stale running 회수 (reclaim)"
RTMP=$(mktemp -d)
export QUEUE_STORE="$RTMP/q.jsonl"; export QUEUE_LOCK_DIR="$RTMP/.lock"
rid=$(bash "$QUEUE" add "stale task" | sed -n 's/^queued: //p')
fid=$(bash "$QUEUE" add "fresh task" | sed -n 's/^queued: //p')
# stale: 24시간 전 running / fresh: 방금 running
old_ts=$(python3 -c "import datetime;print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(hours=24)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
new_ts=$(python3 -c "import datetime;print(datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'))")
printf '{"op":"status_update","id":"%s","new_status":"running","ts":"%s"}\n' "$rid" "$old_ts" >> "$QUEUE_STORE"
printf '{"op":"status_update","id":"%s","new_status":"running","ts":"%s"}\n' "$fid" "$new_ts" >> "$QUEUE_STORE"

# F-AA14: 열린 PR 조회를 반드시 스텁한다. 미스텁이면 기본값 __gh_open_pr_count 가
# 실 `gh api` 를 때려 **실행 시점 repo 상태**(열린 PR 유무)에 결과가 좌우된다.
# CI 는 smoke 잡에 GH_TOKEN 이 없어 조회가 실패→0 으로 떨어지므로 늘 통과했고,
# 로컬은 PR 이 하나라도 열려 있으면 회수가 보류돼 QR.1/3/4 가 깨졌다 — 거짓 PASS 경로.
ZSTUB="$RTMP/gh0"; printf '#!/bin/bash\necho 0\n' > "$ZSTUB"; chmod +x "$ZSTUB"
out=$(QUEUE_OPEN_PR_CMD="$ZSTUB" bash "$QUEUE" reclaim 6 2>&1)
st_old=$(bash "$QUEUE" list --all | awk -v i="$rid" -F'\t' '$1==i{print $2}')
st_new=$(bash "$QUEUE" list --all | awk -v i="$fid" -F'\t' '$1==i{print $2}')
[ "$st_old" = "queued" ] && { echo "  ✓ QR.1 24h 경과 running → queued 회수"; PASS=$((PASS+1)); }   || { echo "  ✗ QR.1 stale entry status=$st_old (want queued)"; FAIL=$((FAIL+1)); }
[ "$st_new" = "running" ] && { echo "  ✓ QR.2 최근 running 은 건드리지 않음 (진행 중 보호)"; PASS=$((PASS+1)); }   || { echo "  ✗ QR.2 fresh entry status=$st_new (want running)"; FAIL=$((FAIL+1)); }
echo "$out" | grep -q "$rid" && { echo "  ✓ QR.3 회수 사유 stderr 표면화"; PASS=$((PASS+1)); }   || { echo "  ✗ QR.3 silent reclaim — 사람이 알 수 없다"; FAIL=$((FAIL+1)); }
nxt=$(bash "$QUEUE" next)
[ "$nxt" = "$rid" ] && { echo "  ✓ QR.4 회수 후 next 가 그 entry 를 집는다"; PASS=$((PASS+1)); }   || { echo "  ✗ QR.4 next=$nxt (want $rid — 회수가 실효 없음)"; FAIL=$((FAIL+1)); }
# F-Z05 정정: reclaim 이 **이미 완료된 작업**의 entry 를 되돌릴 수 있다. 실측(08-19) —
# 루프가 F-Q16 을 완주해 PR #220 을 만들었고 그 안에 status-update done 이 들어 있었는데,
# 미머지 상태라 큐에는 running 으로 남아 있었다. reclaim 이 그걸 queued 로 되돌려,
# #220 머지 전에 다음 firing 이 돌았으면 **같은 일을 또 했을 것**이다.
# 열린 auto-build PR 이 있으면 그 결과가 미머지로 대기 중일 수 있으므로 회수하지 않는다.
echo "Test Q-RG: 열린 PR 있으면 회수 보류"
stale2=$(bash "$QUEUE" add "guarded task" | sed -n 's/^queued: //p')
printf '{"op":"status_update","id":"%s","new_status":"running","ts":"%s"}\n' "$stale2" "$old_ts" >> "$QUEUE_STORE"
# 열린 PR 조회를 스텁으로 주입 — 실 gh 의존 없이 분기만 검증
STUB="$RTMP/gh"; printf '#!/bin/bash\necho 1\n' > "$STUB"; chmod +x "$STUB"
out2=$(QUEUE_OPEN_PR_CMD="$STUB" bash "$QUEUE" reclaim 6 2>&1)
st2=$(bash "$QUEUE" list --all | awk -v i="$stale2" -F'\t' '$1==i{print $2}')
[ "$st2" = "running" ] && { echo "  ✓ QRG.1 열린 PR 있으면 stale running 보존"; PASS=$((PASS+1)); } \
  || { echo "  ✗ QRG.1 status=$st2 (want running — 완료작업 재큐잉 위험)"; FAIL=$((FAIL+1)); }
echo "$out2" | grep -q "열린" && { echo "  ✓ QRG.2 보류 사유 표면화"; PASS=$((PASS+1)); } \
  || { echo "  ✗ QRG.2 silent skip — 왜 회수 안 했는지 알 수 없다"; FAIL=$((FAIL+1)); }
# 열린 PR 0 이면 정상 회수
printf '#!/bin/bash\necho 0\n' > "$STUB"
QUEUE_OPEN_PR_CMD="$STUB" bash "$QUEUE" reclaim 6 >/dev/null 2>&1
st3=$(bash "$QUEUE" list --all | awk -v i="$stale2" -F'\t' '$1==i{print $2}')
[ "$st3" = "queued" ] && { echo "  ✓ QRG.3 열린 PR 0 이면 정상 회수"; PASS=$((PASS+1)); } \
  || { echo "  ✗ QRG.3 status=$st3 (want queued — 가드가 과차단)"; FAIL=$((FAIL+1)); }

echo "Test Q-FC: 조회 불가는 '0건'이 아니라 보류 (F-AH06 fail-closed)"
# 실측(F-AI03): cloud 세션에 gh 가 없어 이 가드가 상시 no-op 이었다. 조회 실패를 "열린 PR
# 0건"으로 읽으면, 완료됐지만 미머지 PR 에 갇힌 작업을 회수해 **같은 일을 두 번 한다**.
# 안전장치는 도구가 없을 때 열리는 게 아니라 닫혀야 한다.
stale3=$(bash "$QUEUE" add "fail-closed task" | sed -n 's/^queued: //p')
printf '{"op":"status_update","id":"%s","new_status":"running","ts":"%s"}\n' "$stale3" "$old_ts" >> "$QUEUE_STORE"

out_fc=$(QUEUE_GH_BIN="$RTMP/nonexistent-gh" bash "$QUEUE" reclaim 6 2>&1)
st_fc=$(bash "$QUEUE" list --all | awk -v i="$stale3" -F'\t' '$1==i{print $2}')
[ "$st_fc" = "running" ] && { echo "  ✓ QFC.1 gh 부재 시 회수 보류 (fail-closed)"; PASS=$((PASS+1)); } \
  || { echo "  ✗ QFC.2 status=$st_fc — gh 없다고 가드가 열렸다(fail-open)"; FAIL=$((FAIL+1)); }
echo "$out_fc" | grep -q '보류' && { echo "  ✓ QFC.3 보류 사유 표면화"; PASS=$((PASS+1)); } \
  || { echo "  ✗ QFC.4 조용한 통과 — 가드가 왜 안 돌았는지 알 수 없다"; FAIL=$((FAIL+1)); }

FSTUB="$RTMP/ghfail"; printf '#!/bin/bash\nexit 1\n' > "$FSTUB"; chmod +x "$FSTUB"
QUEUE_OPEN_PR_CMD="$FSTUB" bash "$QUEUE" reclaim 6 >/dev/null 2>&1
st_fc2=$(bash "$QUEUE" list --all | awk -v i="$stale3" -F'\t' '$1==i{print $2}')
[ "$st_fc2" = "running" ] && { echo "  ✓ QFC.5 조회 실패도 보류"; PASS=$((PASS+1)); } \
  || { echo "  ✗ QFC.6 status=$st_fc2 — 조회 실패를 0건으로 읽었다"; FAIL=$((FAIL+1)); }

unset QUEUE_STORE QUEUE_LOCK_DIR
rm -rf "$RTMP"

echo "Test Q-CORRUPT: git 충돌 마커가 store 에 있으면 침묵 대신 즉시 중단"
# 실사고: 미해결 git 충돌 마커(<<<<<<< HEAD 등)가 auto-build-queue.jsonl 에 커밋돼
# jq 스트림 파싱이 전체 실패했는데, list/next 가 2>/dev/null 로 오류를 삼켜 "빈 큐"로
# 보였다. 실제로는 99건 이상의 queued task 가 여러 라운드 처리되지 않은 채 쌓여 있었는데
# 매 firing 이 "queue empty" 로 조용히 종료해 아무도 눈치채지 못했다.
CTMP=$(mktemp -d); CQUEUE_STORE="$CTMP/q.jsonl"; CLOCK_DIR="$CTMP/.lock"
printf '{"id":"c1","task":"t","created_ts":"2026-01-01T00:00:00Z","status":"queued"}\n' > "$CQUEUE_STORE"
printf '<<<<<<< HEAD\n=======\n>>>>>>> origin/main\n' >> "$CQUEUE_STORE"

out_corrupt=$(QUEUE_STORE="$CQUEUE_STORE" QUEUE_LOCK_DIR="$CLOCK_DIR" bash "$QUEUE" list 2>&1)
rc_corrupt=$?
[ "$rc_corrupt" -ne 0 ] && { echo "  ✓ QC.1 손상 store 에서 list 가 exit≠0"; PASS=$((PASS+1)); } \
  || { echo "  ✗ QC.2 손상 store 인데 list 가 exit 0(침묵 실패)"; FAIL=$((FAIL+1)); }
echo "$out_corrupt" | grep -q '파싱 실패' && { echo "  ✓ QC.3 손상 사유 표면화"; PASS=$((PASS+1)); } \
  || { echo "  ✗ QC.4 손상 사유 미표면화 — 여전히 조용히 삼킴"; FAIL=$((FAIL+1)); }

out_corrupt_next=$(QUEUE_STORE="$CQUEUE_STORE" QUEUE_LOCK_DIR="$CLOCK_DIR" bash "$QUEUE" next 2>&1)
[ $? -ne 0 ] && { echo "  ✓ QC.5 손상 store 에서 next 도 exit≠0"; PASS=$((PASS+1)); } \
  || { echo "  ✗ QC.6 손상 store 인데 next 가 exit 0"; FAIL=$((FAIL+1)); }

rm -rf "$CTMP"

echo ""
echo "─────────────────────────────────────────"
echo "PASS: $PASS   FAIL: $FAIL"

if [ "$FAIL" -eq 0 ]; then
  echo "✓ ALL TESTS PASSED"
  exit 0
else
  echo "✗ SOME TESTS FAILED"
  exit 1
fi
