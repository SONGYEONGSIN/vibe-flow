#!/bin/bash
# /auto-build queue — task 큐 CRUD (Phase 3.0 PR-A)
# 사용:
#   queue.sh add "<task>"        — 신규 entry append (status: queued)
#   queue.sh list [--all]        — queued entry 표시 (--all로 done/aborted 포함)
#   queue.sh remove <id>         — status_update queued → aborted
#   queue.sh clear               — 모든 queued → aborted (일괄)
#
# 영속 store: .claude/memory/auto-build-queue.jsonl (append-only)
# entry payload: {id, task, created_ts, status, depends_on?}
# status_update payload: {op:"status_update", id, new_status, ts}

set -u

CMD="${1:-}"
shift || true

# ── store / lock 경로 (테스트 fixture가 override 가능) ──
PROJECT_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
QUEUE_STORE="${QUEUE_STORE:-${PROJECT_ROOT}/.claude/memory/auto-build-queue.jsonl}"
QUEUE_LOCK_DIR="${QUEUE_LOCK_DIR:-${PROJECT_ROOT}/.claude/.queue.lock}"

mkdir -p "$(dirname "$QUEUE_STORE")"
[ -f "$QUEUE_STORE" ] || touch "$QUEUE_STORE"

# ── lock helpers (macOS flock 미기본 — noclobber 원자 생성 + stale 회수) ──
# #312: mkdir 원자성은 coreutils 구현 의존 — ubuntu-26.04 의 uutils mkdir 은 경쟁 시 둘 다 성공한다.
# mkdir -p 는 lockdir 컨테이너 생성용일 뿐이고, 상호배제는 bash noclobber(O_CREAT|O_EXCL)로
# lockdir/pid 를 만드는 쪽이 보장한다.
# stale 정책: SIGKILL/전원차단 후 lockdir/pid 잔존 시 그 프로세스가 죽었으면 pid 를 회수.
acquire_lock() {
  local tries=50
  until mkdir -p "$QUEUE_LOCK_DIR" 2>/dev/null && ( set -o noclobber; echo $$ > "$QUEUE_LOCK_DIR/pid" ) 2>/dev/null; do
    # stale 검사: lockdir/pid 읽고 kill -0
    local stale_pid=""
    [ -f "$QUEUE_LOCK_DIR/pid" ] && stale_pid=$(cat "$QUEUE_LOCK_DIR/pid" 2>/dev/null || echo "")
    if [ -n "$stale_pid" ] && ! kill -0 "$stale_pid" 2>/dev/null; then
      # owner 죽음 — 회수
      rm -f "$QUEUE_LOCK_DIR/pid" 2>/dev/null || true
      continue
    fi
    tries=$((tries - 1))
    [ "$tries" -le 0 ] && { echo "queue: lock acquisition timeout (held by pid $stale_pid)" >&2; exit 2; }
    sleep 0.05
  done
  LOCK_HELD=1
}

# 보유 중일 때만 해제 — EXIT trap 이 명시적 release 후 다시 불리거나(이중 해제) timeout 으로
# 끝난 비보유 프로세스에서 불리면, 그 사이 다음 프로세스가 잡은 lock 을 지운다 (#312 Windows 실측).
LOCK_HELD=0
release_lock() {
  [ "$LOCK_HELD" = 1 ] || return 0
  LOCK_HELD=0
  rm -f "$QUEUE_LOCK_DIR/pid" 2>/dev/null || true
  rmdir "$QUEUE_LOCK_DIR" 2>/dev/null || true
}

trap 'release_lock' EXIT INT TERM

# ── id / ts helpers ──
gen_id() {
  local hex
  hex=$(openssl rand -hex 2 2>/dev/null || head -c 4 /dev/urandom | xxd -p | head -c 4)
  echo "$(date -u +%Y%m%dT%H%M%SZ)-${hex}"
}

iso_ts() {
  date -u +%Y-%m-%dT%H:%M:%SZ
}

# ── NFC 정규화 (macOS NFD 회피, commit_pushed hook 패턴 일관) ──
nfc() {
  local input="$1"
  if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$input" | python3 -c "import sys, unicodedata; sys.stdout.write(unicodedata.normalize('NFC', sys.stdin.read()))"
  else
    printf '%s' "$input"
  fi
}

# ── 무결성 가드 ──
# 실사고: git 충돌 마커(<<<<<<< HEAD 등)가 store 에 그대로 커밋돼 jq 스트림 파싱이
# 전체 실패했고, list/next 둘 다 2>/dev/null 로 오류를 삼켜 "큐 빈 상태"로 보였다.
# 그 결과 실제로는 99건 이상 쌓인 queued task 가 여러 라운드 동안 전혀 처리되지
# 않았는데도 매 firing 이 "queue empty" 로 정상 종료해 아무도 눈치채지 못했다.
# 침묵 대신 즉시 중단한다 — 손상은 사람이 봐야 한다.
if [ -s "$QUEUE_STORE" ] && ! jq -s empty "$QUEUE_STORE" 2>/dev/null; then
  echo "queue: ${QUEUE_STORE} 파싱 실패 — 손상(예: 미해결 git 충돌 마커) 의심. list/next 를 침묵 실패시키는 대신 즉시 중단한다. 수동 확인 필요." >&2
  exit 3
fi

# ── 명령 분기 ──
case "$CMD" in

  add)
    TASK_RAW="${1:-}"
    [ -z "$TASK_RAW" ] && { echo "queue add: <task> 필수" >&2; exit 1; }
    TASK=$(nfc "$TASK_RAW")
    ID=$(gen_id)
    TS=$(iso_ts)
    DEPENDS_ON="${2:-}"

    LINE=$(jq -nc \
      --arg id "$ID" \
      --arg task "$TASK" \
      --arg created_ts "$TS" \
      --arg status "queued" \
      --arg depends_on "$DEPENDS_ON" \
      'if $depends_on == "" then
         {id:$id, task:$task, created_ts:$created_ts, status:$status}
       else
         {id:$id, task:$task, created_ts:$created_ts, status:$status, depends_on:$depends_on}
       end')

    acquire_lock
    echo "$LINE" >> "$QUEUE_STORE"
    release_lock

    echo "queued: $ID"
    ;;

  list)
    SHOW_ALL=0
    [ "${1:-}" = "--all" ] && SHOW_ALL=1

    # entry 라인별 최신 status fold (status_update 라인 반영)
    jq -rs --argjson all "$SHOW_ALL" '
      reduce .[] as $l ({};
        if ($l | has("op")) and $l.op == "status_update" then
          if .[$l.id] then .[$l.id].status = $l.new_status else . end
        elif ($l | has("id")) and ($l | has("task")) then
          .[$l.id] = $l
        else . end
      )
      | to_entries
      | map(.value)
      | sort_by(.created_ts)
      | if $all == 1 then . else map(select(.status == "queued")) end
      | .[]
      | "\(.id)\t\(.status)\t\(.created_ts)\t\(.task)"
    ' "$QUEUE_STORE" 2>/dev/null
    ;;

  remove)
    TARGET_ID="${1:-}"
    [ -z "$TARGET_ID" ] && { echo "queue remove: <id> 필수" >&2; exit 1; }

    LINE=$(jq -nc \
      --arg id "$TARGET_ID" \
      --arg ts "$(iso_ts)" \
      '{op:"status_update", id:$id, new_status:"aborted", ts:$ts}')

    acquire_lock
    echo "$LINE" >> "$QUEUE_STORE"
    release_lock

    echo "aborted: $TARGET_ID"
    ;;

  next)
    # status=queued 첫 entry id 출력 + status_update running 라인 append
    acquire_lock
    # F-AQ03: jq stderr 를 /dev/null 로 버리면 QUEUE_STORE 파싱 실패(예: 미해결
    # git 충돌 마커 잔존)도 "큐 비어있음"과 동일하게 빈 ID 로 보인다 — 호출측
    # (run-cloud.sh) 이 둘을 구분 못해 실제로는 파싱이 깨진 것을 "empty" 로 오독한다.
    # 실측(2026-09-18): #260 머지 전 상태에서 .claude/memory/auto-build-queue.jsonl 에
    # <<<<<<< HEAD 등 미해결 마커가 있는 채로 next 를 호출하면 jq 가 exit 5(parse error)로
    # 죽는데, 이 2>/dev/null 이 그 에러를 삼켜 이전엔 종료 코드까지 무시됐다.
    JQ_ERR="$(mktemp)"
    ID=$(jq -rs '
      reduce .[] as $l ({};
        if ($l | has("op")) and $l.op == "status_update" then
          if .[$l.id] then .[$l.id].status = $l.new_status else . end
        elif ($l | has("id")) and ($l | has("task")) then
          .[$l.id] = $l
        else . end
      )
      | to_entries
      | map(.value)
      | sort_by(.created_ts)
      | map(select(.status == "queued"))
      | if length > 0 then .[0].id else "" end
    ' "$QUEUE_STORE" 2>"$JQ_ERR")
    JQ_RC=$?

    if [ "$JQ_RC" -ne 0 ]; then
      echo "queue next: $QUEUE_STORE 파싱 실패(jq exit $JQ_RC) — 이것은 '큐 비어있음'이 아니다: $(cat "$JQ_ERR" 2>/dev/null)" >&2
      rm -f "$JQ_ERR"
      release_lock
      exit 1
    fi
    rm -f "$JQ_ERR"

    if [ -n "$ID" ]; then
      jq -nc --arg id "$ID" --arg ts "$(iso_ts)" \
        '{op:"status_update", id:$id, new_status:"running", ts:$ts}' >> "$QUEUE_STORE"
      echo "$ID"
    fi
    release_lock
    ;;

  reclaim)
    # F-Z05: run-cloud.sh 는 entry 를 running 으로 표시하고 "이제 네가 P0~P5 를 하라"는
    # 안내문만 stderr 로 낸 뒤 exit 0 한다. 그 인계가 이뤄지지 않으면 entry 는 running 에
    # 영구 잔류하고, running 은 queued 도 done 도 아니라 다음 firing 의 `next` 가 다시
    # 집지 않는다 — 작업이 큐에서 조용히 증발한다(2026-08-18 실측: heartbeat 의 마지막
    # 레코드 7초 뒤 running 이 생긴 채 그대로).
    # N시간 이상 running 인 entry 를 queued 로 되돌린다. 진행 중일 수 있는 최근 running 은
    # 건드리지 않는다 — 회수 임계는 1 사이클 최대 소요보다 넉넉해야 한다.
    HOURS="${1:-6}"
    case "$HOURS" in ''|*[!0-9]*) echo "usage: reclaim [<시간, 기본 6>]" >&2; exit 1 ;; esac

    # F-Z05 정정 (2026-08-19 실측): reclaim 이 **이미 완료된 작업**을 되돌릴 수 있다.
    # 루프가 F-Q16 을 완주해 PR #220 을 만들었고 그 안에 status-update done 이 있었는데,
    # 미머지라 큐에는 running 으로 남아 있었다 — reclaim 이 그걸 queued 로 되돌려,
    # #220 머지 전에 다음 firing 이 돌았으면 같은 일을 또 했을 것이다.
    # 열린 auto-build PR 이 있으면 그 결과가 미머지로 대기 중일 수 있으므로 회수를 보류한다
    # (F-Y15 와 같은 조건 — 진행 상태가 미머지 PR 안에 갇히는 문제).
    # F-AH06 (fail-closed): 조회 불가를 "열린 PR 0건"으로 읽지 않는다. 실측(F-AI03) —
    # cloud 세션에 gh 가 없어 이 가드가 상시 no-op 이었다. 조회가 죽었는데 통과시키면
    # 완료됐지만 미머지 PR 에 갇힌 작업을 회수해 **같은 일을 두 번 한다**(F-Z05 의 원인).
    # 안전장치는 도구가 없을 때 열리는 게 아니라 닫혀야 한다.
    GH_BIN="${QUEUE_GH_BIN:-gh}"
    OPEN_PR_CMD="${QUEUE_OPEN_PR_CMD:-}"
    if [ -z "$OPEN_PR_CMD" ]; then
      if command -v "$GH_BIN" >/dev/null 2>&1; then
        OPEN_PR_CMD="__gh_open_pr_count"
      else
        echo "queue reclaim: 보류 — gh 부재로 열린 PR 확인 불가. 조회 불가는 '0건'이 아니다(F-AH06)" >&2
        exit 0
      fi
    fi
    if [ -n "$OPEN_PR_CMD" ]; then
      if [ "$OPEN_PR_CMD" = "__gh_open_pr_count" ]; then
        OPEN_N=$("$GH_BIN" api 'repos/:owner/:repo/pulls?state=open' --jq 'length' 2>/dev/null) || {
          echo "queue reclaim: 보류 — 열린 PR 조회 실패(인증·네트워크). 실패를 '0건'으로 읽지 않는다(F-AH06)" >&2
          exit 0; }
      else
        OPEN_N=$(bash "$OPEN_PR_CMD" 2>/dev/null) || {
          echo "queue reclaim: 보류 — 열린 PR 조회 명령 실패(F-AH06)" >&2
          exit 0; }
      fi
      OPEN_N=$(printf '%s' "${OPEN_N:-0}" | tr -dc '0-9'); OPEN_N="${OPEN_N:-0}"
      if [ "$OPEN_N" -gt 0 ] 2>/dev/null; then
        echo "queue reclaim: 보류 — 열린 PR ${OPEN_N}건. 완료된 작업이 미머지 PR 에 대기 중일 수 있어 회수하지 않는다(F-Z05)" >&2
        exit 0
      fi
    fi

    acquire_lock
    CUTOFF=$(python3 -c "import datetime,sys;print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(hours=int(sys.argv[1]))).strftime('%Y-%m-%dT%H:%M:%SZ'))" "$HOURS" 2>/dev/null)
    if [ -z "$CUTOFF" ]; then release_lock; echo "queue reclaim: 시각 계산 실패" >&2; exit 1; fi
    # 접기(fold): 마지막 status_update 가 running 이고 그 ts 가 CUTOFF 이전인 entry
    STALE=$(jq -rs --arg cut "$CUTOFF" '
      (map(select(.op=="status_update")) | group_by(.id) | map(max_by(.ts))) as $last
      | $last[] | select(.new_status=="running") | select(.ts < $cut) | .id' "$QUEUE_STORE" 2>/dev/null | tr -d '\r')
    n=0
    for sid in $STALE; do
      jq -nc --arg id "$sid" --arg ts "$(iso_ts)" \
        '{op:"status_update", id:$id, new_status:"queued", ts:$ts}' >> "$QUEUE_STORE"
      # silent reclaim 금지 — 왜 되돌아왔는지 사람이 알아야 한다
      echo "queue reclaim: $sid — ${HOURS}h 이상 running (인계 미완). queued 로 회수" >&2
      n=$((n+1))
    done
    release_lock
    echo "reclaimed $n entry" >&2
    ;;

  status-update)
    TARGET_ID="${1:-}"
    NEW_STATUS="${2:-}"
    if [ -z "$TARGET_ID" ] || [ -z "$NEW_STATUS" ]; then
      echo "queue status-update: <id> <new_status> 필수" >&2
      exit 1
    fi

    LINE=$(jq -nc \
      --arg id "$TARGET_ID" \
      --arg new_status "$NEW_STATUS" \
      --arg ts "$(iso_ts)" \
      '{op:"status_update", id:$id, new_status:$new_status, ts:$ts}')

    acquire_lock
    echo "$LINE" >> "$QUEUE_STORE"
    release_lock

    echo "$NEW_STATUS: $TARGET_ID"
    ;;

  clear)
    # 모든 status=queued entry에 대해 status_update aborted 일괄 append
    QUEUED_IDS=$(jq -rs '
      reduce .[] as $l ({};
        if ($l | has("op")) and $l.op == "status_update" then
          if .[$l.id] then .[$l.id].status = $l.new_status else . end
        elif ($l | has("id")) and ($l | has("task")) then
          .[$l.id] = $l
        else . end
      )
      | to_entries
      | map(select(.value.status == "queued") | .key)
      | .[]
    ' "$QUEUE_STORE" 2>/dev/null | tr -d '\r')
    # tr -d '\r': Windows jq.exe CRLF. 다중 라인이라 아래 `while read <<< "$QUEUED_IDS"` 의
    # 마지막을 뺀 전 id 에 \r 이 남아 status_update 가 매칭되지 않았다 (clear 후에도 queued 잔존).

    [ -z "$QUEUED_IDS" ] && { echo "queue clear: queued entry 없음"; exit 0; }

    TS=$(iso_ts)
    acquire_lock
    while IFS= read -r ID; do
      jq -nc --arg id "$ID" --arg ts "$TS" \
        '{op:"status_update", id:$id, new_status:"aborted", ts:$ts}' >> "$QUEUE_STORE"
    done <<< "$QUEUED_IDS"
    release_lock

    COUNT=$(echo "$QUEUED_IDS" | wc -l | tr -d ' ')
    echo "cleared: $COUNT queued → aborted"
    ;;

  ""|help|-h|--help)
    cat <<'USAGE'
queue.sh — /auto-build task 큐 CRUD

사용:
  queue.sh add "<task>" [depends_on_id]
  queue.sh list [--all]
  queue.sh remove <id>
  queue.sh clear
  queue.sh next                       # status=queued 첫 entry pop + running 마킹
  queue.sh status-update <id> <status># 단일 status_update 라인 append (run-queue 전용)

영속 store: $QUEUE_STORE (기본 .claude/memory/auto-build-queue.jsonl)
USAGE
    if [ "$CMD" = "" ]; then
      exit 1
    else
      exit 0
    fi
    ;;

  *)
    echo "queue.sh: unknown command '$CMD'" >&2
    echo "use: add | list | remove | clear | next | status-update | reclaim" >&2
    exit 1
    ;;
esac
