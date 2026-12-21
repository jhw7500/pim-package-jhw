#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pim-cam-liveness.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

export PIM_LIB="$ROOT/dist/pim/opt/pim/lib"
export PIM_BIN="$ROOT/dist/pim/opt/pim/bin"
export PIM_CAMERA_RUN_DIR="$WORK/run"
export PIM_CAMERA_STATE_DIR="$WORK/state"
export PIM_CAMERA_BOOT_ID_FILE="$WORK/boot-id"
export PIM_CAMERA_PROC_ROOT="$WORK/proc"
export PIM_CAMERA_PROCESS_ROOT="$WORK/procroot"
export PIM_CAMERA_BG_CHECKER="$WORK/stub/bg_checker.sh"
export PIM_CAMERA_ACTION_LOG="$WORK/action-log"
export PIM_CAMERA_RUNTIME_JSON="$PIM_CAMERA_RUN_DIR/config/pim_runtime.json"
export PIM_CAMERA_RUNTIME_VALIDATOR="$PIM_BIN/camera_runtime_config.py"
export PIM_CAMERA_DEVICE_ROOT="$WORK/dev"
export PIM_CAMERA_BG_FLAG_FILE="$WORK/bg_chk_flag.bin"
export PIM_CAMERA_INIT_FLAG="$WORK/init_cam_flag"
export PIM_CAMERA_RESTART_FLAG="$WORK/restart_flag"
export PIM_CAMERA_CALL_LOG="$WORK/calls"
export PIM_CAMERA_LIVENESS_NOW=100
export PIM_CAMERA_V4L2_CTL=v4l2-ctl
export PIM_CAMERA_SYSTEMCTL=systemctl
export PIM_CAMERA_VCM_COMMAND=vcm
export PIM_CAMERA_LIVENESS_START_WAIT_SEC=100
EDGE_TEMPLATE="$ROOT/dist/pim/opt/pim/config/edgeconf_pim_base.json"
ORD_TEMPLATE="$ROOT/dist/pim/opt/pim/config/ord_vcm_conf.json"
DAEMON_PID=4242
PIM_CAMERA_REAL_JQ=$(command -v jq)
PIM_CAMERA_REAL_CAT=$(command -v cat)
PIM_CAMERA_REAL_MKDIR=$(command -v mkdir)
export PIM_CAMERA_REAL_JQ PIM_CAMERA_REAL_CAT PIM_CAMERA_REAL_MKDIR PIM_CAMERA_JQ_LOG="$WORK/jq-calls"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect_rc() { local wanted=$1; shift; set +e; "$@"; local got=$?; set -e; [ "$got" -eq "$wanted" ] || fail "expected rc=$wanted got=$got: $*"; }
count_log() { grep -Fxc "$1" "$PIM_CAMERA_CALL_LOG" 2>/dev/null || true; }
fingerprint() { [ -e "$1" ] && cksum "$1" || printf 'absent\n'; }
reject_effects() {
    ! grep -Eq '^(restart:|start:vcm|start:bg|request:)' "$PIM_CAMERA_CALL_LOG" || { cat "$PIM_CAMERA_CALL_LOG" >&2; fail "$1 performed a liveness effect"; }
}

# cam_liveness_restart_bg 가 BG 에 넘기는 지연은 cam_start_policy.sh 의 정책값이다.
# 여기에 숫자를 박아 두면 정책이 바뀌는 순간 이 파일이 조용히 죽는다 — 기동 건수를
# 세는 단정은 패턴이 안 맞아 0 이 되고, 0 을 기대하는 쪽은 그래서 통과해 버린다.
# shellcheck source=/dev/null
source "$PIM_LIB/cam_start_policy.sh"
BG_START="start:bg $CAM_APP_PLAY_DELAY_SEC_DEFAULT"
# 케이스 (11) 은 교체된 런타임 문서를 다시 읽었다는 것을 기동 인자로 증명한다.
# 그러려면 기본값과 달라야 하므로 정책값을 피해서 고르고, 그 조건을 단정해 둔다.
BG_REARM_DELAY=7
[ "$BG_REARM_DELAY" != "$CAM_APP_PLAY_DELAY_SEC_DEFAULT" ] \
    || fail 're-arm 지연이 정책 기본값과 같으면 런타임 재독을 증명하지 못한다'
force_tick_guard_rc() {
    local forced_rc=$1
    (
        _cl_active_guard() { return "$forced_rc"; }
        cam_liveness_tick
    )
}
monitor_config_reload() { printf 'config-reload\n' >> "$PIM_CAMERA_CALL_LOG"; }
monitor_effect_count() { grep -Ec '^(request:|restart:|start:vcm|config-reload$)' "$PIM_CAMERA_CALL_LOG" || true; }
fake_stat() {
    local start=${1:-111}
    mkdir -p "$PIM_CAMERA_PROC_ROOT/$DAEMON_PID"
    { printf '%s' "$DAEMON_PID (cam-operate) S"; for _ in $(seq 1 18); do printf ' 0'; done; printf ' %s 0 0\n' "$start"; } > "$PIM_CAMERA_PROC_ROOT/$DAEMON_PID/stat"
}
fake_named_process() {
    local pid=$1 name=$2 start=$3
    mkdir -p "$PIM_CAMERA_PROC_ROOT/$pid"
    printf '%s\n' "$name" > "$PIM_CAMERA_PROC_ROOT/$pid/comm"
    { printf '%s (%s) S' "$pid" "$name"; for _ in $(seq 1 18); do printf ' 0'; done; printf ' %s 0 0\n' "$start"; } > "$PIM_CAMERA_PROC_ROOT/$pid/stat"
}
# A BG candidate is a /proc entry whose argv is exactly the checker path plus a
# numeric delay, in either the bare or the /bin/bash form.
fake_bg_process() {
    local pid=$1 start=${2:-777} delay=${3:-4} argv=${4:-bash}
    mkdir -p "$PIM_CAMERA_PROCESS_ROOT/$pid"
    case "$argv" in
        bash)  printf '/bin/bash\0%s\0%s\0' "$PIM_CAMERA_BG_CHECKER" "$delay" ;;
        bare)  printf '%s\0%s\0' "$PIM_CAMERA_BG_CHECKER" "$delay" ;;
        other) printf '/bin/bash\0%s\0%s\0' "$WORK/stub/not_the_bg.sh" "$delay" ;;
        nodelay) printf '/bin/bash\0%s\0notanumber\0' "$PIM_CAMERA_BG_CHECKER" ;;
    esac > "$PIM_CAMERA_PROCESS_ROOT/$pid/cmdline"
    { printf '%s (bash) S' "$pid"; for _ in $(seq 1 18); do printf ' 0'; done; printf ' %s 0 0\n' "$start"; } \
        > "$PIM_CAMERA_PROCESS_ROOT/$pid/stat"
}
bg_candidate_count() { ls "$PIM_CAMERA_PROCESS_ROOT" 2>/dev/null | wc -l; }
action_log_count() { grep -Fc "$1" "$PIM_CAMERA_ACTION_LOG" 2>/dev/null || true; }

write_runtime() {
    mkdir -p "$(dirname "$PIM_CAMERA_RUNTIME_JSON")" "$PIM_CAMERA_DEVICE_ROOT"
    jq -s '
        .[1] + {VHL_CAM:.[0].VHL_CAM, NETWORK:.[0].NETWORK} |
        .VHL_CAM.capture.enable=false |
        .VHL_CAM.i2c2.ch0.enable=true |
        .VHL_CAM.i2c2.ch1.enable=false |
        .VHL_CAM.i2c1.ch2.enable=false |
        .VHL_CAM.i2c1.ch3.enable=false |
        .VHL_CAM.v4l_map={csi0_subdev:2,csi1_subdev:3}
    ' "$EDGE_TEMPLATE" "$ORD_TEMPLATE" > "$PIM_CAMERA_RUNTIME_JSON"
}
export_owner_context() {
    local owner
    owner=$(cat "$PIM_CAMERA_RUN_DIR/owner.json")
    export PIM_CAMERA_OWNER_BOOT_ID PIM_CAMERA_OWNER_INVOCATION PIM_CAMERA_OWNER_PID
    export PIM_CAMERA_OWNER_PROC_START_TIME PIM_CAMERA_OWNER_TOKEN PIM_CAMERA_OWNER_CREATED_AT
    PIM_CAMERA_OWNER_BOOT_ID=$(jq -r .boot_id <<<"$owner")
    PIM_CAMERA_OWNER_INVOCATION=$(jq -r .invocation_id <<<"$owner")
    PIM_CAMERA_OWNER_PID=$(jq -r .pid <<<"$owner")
    PIM_CAMERA_OWNER_PROC_START_TIME=$(jq -r .proc_start_time <<<"$owner")
    PIM_CAMERA_OWNER_TOKEN=$(jq -r .token <<<"$owner")
    PIM_CAMERA_OWNER_CREATED_AT=$(jq -r .created_at <<<"$owner")
}
owner_at() {
    local lifecycle=$1
    cam_owner_create "$DAEMON_PID"
    if [ "$lifecycle" != STARTING ]; then
        cam_owner_set_lifecycle ACTIVE
        [ "$lifecycle" = ACTIVE ] || cam_owner_set_lifecycle "$lifecycle"
    fi
    export_owner_context
}
reset_case() {
    rm -rf "$PIM_CAMERA_RUN_DIR" "$PIM_CAMERA_STATE_DIR" "$PIM_CAMERA_PROC_ROOT" "$PIM_CAMERA_DEVICE_ROOT" "$PIM_CAMERA_PROCESS_ROOT"
    mkdir -p "$PIM_CAMERA_RUN_DIR" "$PIM_CAMERA_STATE_DIR" "$PIM_CAMERA_PROC_ROOT" "$PIM_CAMERA_DEVICE_ROOT" "$PIM_CAMERA_PROCESS_ROOT"
    : > "$PIM_CAMERA_ACTION_LOG"
    _CL_BG_ATTEMPTS=0
    _CL_BG_SCAN_ERROR=0
    _CL_BG_ABSENT_LOGGED=0
    _CL_BG_CACHE_PID=''
    _CL_BG_CACHE_START=''
    _CL_BG_CACHE_PATH=''
    # shellcheck disable=SC2034  # read by _cl_bg_tick in cam_liveness.sh
    CAM_BG_CHECKER_FIRST_RECORD=''
    export PIM_CAMERA_BG_CHECKER="$WORK/stub/bg_checker.sh"
    printf 'boot-a\n' > "$PIM_CAMERA_BOOT_ID_FILE"
    : > "$PIM_CAMERA_CALL_LOG"
    : > "$WORK/procs"
    rm -f "$PIM_CAMERA_BG_FLAG_FILE" "$PIM_CAMERA_INIT_FLAG" "$PIM_CAMERA_RESTART_FLAG"
    export ORD_STATE=active ORD_RESTART_RC=0 PIM_CAMERA_PGREP_ERROR= SUBDEV_RC=0 VCM_START_RC=0
    unset PIM_CAMERA_TEST_VCM_PID PIM_CAMERA_TEST_GSTAPP_PID
    export PIM_CAMERA_V4L2_CTL=v4l2-ctl PIM_CAMERA_VCM_COMMAND=vcm
    PIM_CAMERA_LIVENESS_QUIESCED=0
    PIM_CAMERA_LIVENESS_GRACE_UNTIL=0
    PIM_CAMERA_LIVENESS_GRACE_USES=0
    export PIM_CAMERA_LIVENESS_QUIESCED PIM_CAMERA_LIVENESS_GRACE_UNTIL PIM_CAMERA_LIVENESS_GRACE_USES
    _CR_LIFECYCLE_KEY=''
    _CR_LIFECYCLE_VAL=''
    _CL_GUARD_CACHE_KEY=''
    _CL_GUARD_CACHE_VAL=''
    _CL_RUNTIME_APP_KEY=''
    _CL_RUNTIME_APP_VAL=''
    _CL_PROCESS_PID_CACHE=()
    _CL_PROCESS_START_CACHE=()
    _CAM_RUNTIME_VALIDATED_KEY=''
    fake_stat
    write_runtime
}
set_counter() {
    local failures=$1 id=00000000-0000-4000-8000-000000000001 owner request terminal history result
    mkdir -p "$PIM_CAMERA_STATE_DIR/recovery" "$PIM_CAMERA_STATE_DIR/recovery/history" "$PIM_CAMERA_RUN_DIR/recovery/results"
    _cr_state_template | jq --argjson failures "$failures" --arg id "$id" '.actions.gstapp_restart.failed=$failures | .actions.gstapp_restart.attempted=$failures | .actions.gstapp_restart.consecutive_failures=$failures | if $failures>0 then .actions.gstapp_restart.last_request_id=$id | .actions.gstapp_restart.last_started_at=1 | .actions.gstapp_restart.last_finished_at=1 | .actions.gstapp_restart.last_status="FAILED" | .actions.gstapp_restart.last_rc=1 else . end' > "$PIM_CAMERA_STATE_DIR/recovery/state.json"
    [ "$failures" -gt 0 ] || return 0
    owner=$(cat "$PIM_CAMERA_RUN_DIR/owner.json")
    request=$(jq -cn --arg id "$id" --argjson owner "$owner" '{id:$id,type:"gstapp_restart",source:"liveness",reason:"gstapp process absent",status:"PENDING",created_at:1,owner:$owner}')
    terminal=$(jq -c '.status="FAILED" | .rc=1 | .finished_at=1' <<<"$request")
    history=$(jq -cn --argjson request "$terminal" --arg id "$id" '{request:$request,actions:[{action:"gstapp_restart",request_id:$id,status:"FAILED",started_at:1,finished_at:1,rc:1}]}')
    result=$(jq -c '{id,type,status,rc,source,reason,created_at,finished_at}' <<<"$terminal")
    printf '%s\n' "$history" > "$PIM_CAMERA_STATE_DIR/recovery/history/$id.json"
    printf '%s\n' "$result" > "$PIM_CAMERA_RUN_DIR/recovery/results/$id.json"
}
clear_leases() { rm -f "$PIM_CAMERA_RUN_DIR/recovery/pending.json" "$PIM_CAMERA_RUN_DIR/recovery/active.json"; }
prepare_gst_missing() {
    printf 'vcm\n' > "$WORK/procs"
    export ORD_STATE=active
    touch "$PIM_CAMERA_DEVICE_ROOT/video3"
    set_counter "${1:-0}"
}

mkdir -p "$WORK/stub"
cat > "$WORK/stub/systemctl" <<'SH'
#!/bin/sh
printf 'systemctl:%s\n' "$*" >> "$PIM_CAMERA_CALL_LOG"
case "$1" in
  is-active) printf '%s\n' "$ORD_STATE"; [ "$ORD_STATE" = active ] && exit 0 || [ "$ORD_STATE" = inactive ] && exit 3 || exit 4 ;;
  restart) printf 'restart:%s\n' "$2" >> "$PIM_CAMERA_CALL_LOG"; exit "$ORD_RESTART_RC" ;;
  stop) printf 'stop-service:%s\n' "$2" >> "$PIM_CAMERA_CALL_LOG"; exit 0 ;;
esac
exit 64
SH
cat > "$WORK/stub/pgrep" <<'SH'
#!/bin/sh
target=
for arg; do target=$arg; done
printf 'pgrep:%s\n' "$*" >> "$PIM_CAMERA_CALL_LOG"
[ "$PIM_CAMERA_PGREP_ERROR" = "$target" ] && exit 8
grep -Fqx "$target" "$WORK/procs" 2>/dev/null || exit $?
case "$target" in
  vcm) [ -z "${PIM_CAMERA_TEST_VCM_PID:-}" ] || printf '%s\n' "$PIM_CAMERA_TEST_VCM_PID" ;;
  gstApp) [ -z "${PIM_CAMERA_TEST_GSTAPP_PID:-}" ] || printf '%s\n' "$PIM_CAMERA_TEST_GSTAPP_PID" ;;
esac
SH
cat > "$WORK/stub/bg_checker.sh" <<'SH'
#!/bin/sh
# Stands in for BG_Check_for_pim.sh: records the launch and registers itself as a
# live candidate in the fake process root, then exits.  Presence is decided by
# those files, so the stub does not need to stay resident.
printf 'start:bg %s\n' "$1" >> "$PIM_CAMERA_CALL_LOG"
pid=$$
mkdir -p "$PIM_CAMERA_PROCESS_ROOT/$pid"
printf '/bin/bash\0%s\0%s\0' "$PIM_CAMERA_BG_CHECKER" "$1" > "$PIM_CAMERA_PROCESS_ROOT/$pid/cmdline"
{ printf '%s (bash) S' "$pid"; i=0; while [ "$i" -lt 18 ]; do printf ' 0'; i=$((i+1)); done; printf ' 777 0 0\n'; } \
    > "$PIM_CAMERA_PROCESS_ROOT/$pid/stat"
SH
chmod +x "$WORK/stub/bg_checker.sh"
cat > "$WORK/stub/bg_dead.sh" <<'SH'
#!/bin/sh
# Stands in for a BG that cannot come up (BG_Check_for_pim.sh exits 64 when jq is
# missing or the runtime is invalid): records the attempt and never registers.
printf 'start:bg %s\n' "$1" >> "$PIM_CAMERA_CALL_LOG"
SH
chmod +x "$WORK/stub/bg_dead.sh"
# The launch is backgrounded, so the assertions must synchronise on it rather
# than race it.
bg_settle() { wait 2>/dev/null || true; }
: > "$WORK/stub/not_the_bg.sh"

cat > "$WORK/stub/v4l2-ctl" <<'SH'
#!/bin/sh
printf 'v4l2:%s\n' "$*" >> "$PIM_CAMERA_CALL_LOG"
exit "$SUBDEV_RC"
SH
cat > "$WORK/stub/vcm" <<'SH'
#!/bin/sh
printf 'start:vcm\n' >> "$PIM_CAMERA_CALL_LOG"
[ "$VCM_START_RC" -eq 0 ] || exit "$VCM_START_RC"
printf 'vcm\n' >> "$WORK/procs"
exit 0
SH
cat > "$WORK/stub/vcm-pre-exec" <<'SH'
#!/bin/sh
printf 'vcm-pre-exec\n' >> "$PIM_CAMERA_CALL_LOG"
: > "$WORK/vcm-hook-ready"
while [ ! -e "$WORK/vcm-hook-release" ]; do /bin/sleep 0.01; done
SH
cat > "$WORK/stub/vcm-slow-pre-exec" <<'SH'
#!/bin/sh
printf 'vcm-slow-pre-exec\n' >> "$PIM_CAMERA_CALL_LOG"
/bin/sleep 2
SH
cat > "$WORK/stub/logger" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$WORK/stub/sleep" <<'SH'
#!/bin/sh
/bin/sleep 0.01
SH
cat > "$WORK/stub/jq" <<'SH'
#!/bin/sh
printf 'jq\n' >> "$PIM_CAMERA_JQ_LOG"
exec "$PIM_CAMERA_REAL_JQ" "$@"
SH
# Records every exec of cat, to prove the candidate scan does none.  It lives in
# its own directory rather than the shared stub dir, and rather than being a
# shell function named cat, so only the measured window pays for it and the
# file's own `cat > stub` lines keep resolving to the real binary.
mkdir -p "$WORK/catstub"
cat > "$WORK/catstub/cat" <<'SH'
#!/bin/sh
printf 'cat %s\n' "$*" >> "$WORK/cat-calls"
exec "$PIM_CAMERA_REAL_CAT" "$@"
SH
chmod +x "$WORK/catstub/cat"
# Same idea for mkdir, to prove a warm iteration leaves the existing run dir alone.
mkdir -p "$WORK/mkdirstub"
cat > "$WORK/mkdirstub/mkdir" <<'SH'
#!/bin/sh
printf 'mkdir %s\n' "$*" >> "$WORK/mkdir-calls"
exec "$PIM_CAMERA_REAL_MKDIR" "$@"
SH
chmod +x "$WORK/mkdirstub/mkdir"
chmod +x "$WORK/stub"/*
export WORK PATH="$WORK/stub:$PATH"

# shellcheck source=/dev/null
source "$PIM_LIB/cam_recovery.sh"
# shellcheck source=/dev/null
source "$PIM_LIB/cam_recovery_actions.sh"
# shellcheck source=/dev/null
source "$PIM_LIB/cam_operate_control.sh"
_cr_fsync_file() { :; }
_cr_fsync_dir() { :; }

LIVENESS="$PIM_LIB/cam_liveness.sh"
[ -f "$LIVENESS" ] || fail "Task 5 liveness library is missing: $LIVENESS"
# shellcheck source=/dev/null
source "$LIVENESS"

eval "$(declare -f cam_request_submit | sed '1s/cam_request_submit/cam_request_submit_real/')"
cam_request_submit() {
    printf 'request:%s\n' "$1" >> "$PIM_CAMERA_CALL_LOG"
    cam_request_submit_real "$@"
}

echo '=== warm monitor loop avoids periodic jq and observes owner transition ==='
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
# BG present: this case measures the steady-state loop, and a BG restart
# legitimately costs one jq of its own to resolve the delay.
fake_bg_process 6099
: > "$PIM_CAMERA_JQ_LOG"
expect_rc 1 cam_monitor_control_iteration monitor_config_reload
cold_jq_spawns=$(wc -l < "$PIM_CAMERA_JQ_LOG")
# owner_at 의 lifecycle 쓰기가 같은 프로세스의 lifecycle 캐시를 채우므로(이슈 #168) 반복은 owner
# 파일을 jq 로 다시 읽지 않는다 — 예전에는 3 이었다.
[ "$cold_jq_spawns" -eq 2 ] || fail "cold monitor iteration spawned jq $cold_jq_spawns times instead of 2"
expect_rc 1 cam_monitor_control_iteration monitor_config_reload
warm_jq_spawns=$(wc -l < "$PIM_CAMERA_JQ_LOG")
[ "$warm_jq_spawns" -eq "$cold_jq_spawns" ] || fail 'warm monitor iteration spawned periodic jq'
# 데운 바퀴는 경로·프로세스 시작 시각을 위해 서브셸을 띄우지 않고, boot_id 를 cat 으로 읽지 않고,
# 이미 있는 실행 폴더에 mkdir 을 띄우지 않고, BG 를 /proc 전수 검사로 다시 찾지 않는다(#286).
# 경로 함수와 _cr_proc_start 는 $(…) 로 불리던 자리이므로 호출 수로 세고, cat·mkdir 은 PATH 스텁으로
# exec 를 센다. 감싼 함수는 원래 함수를 그대로 부르므로 판정은 바뀌지 않는다.
: > "$WORK/hot-calls"; : > "$WORK/cat-calls"; : > "$WORK/mkdir-calls"
eval "$(declare -f _cr_owner_file | sed '1s/_cr_owner_file/_cr_owner_file_real286/')"
eval "$(declare -f _cr_pending_file | sed '1s/_cr_pending_file/_cr_pending_file_real286/')"
eval "$(declare -f _cr_active_file | sed '1s/_cr_active_file/_cr_active_file_real286/')"
eval "$(declare -f _cr_proc_start | sed '1s/_cr_proc_start/_cr_proc_start_real286/')"
eval "$(declare -f cam_bg_checker_records | sed '1s/cam_bg_checker_records/cam_bg_checker_records_real286/')"
_cr_owner_file() { printf '_cr_owner_file\n' >> "$WORK/hot-calls"; _cr_owner_file_real286 "$@"; }
_cr_pending_file() { printf '_cr_pending_file\n' >> "$WORK/hot-calls"; _cr_pending_file_real286 "$@"; }
_cr_active_file() { printf '_cr_active_file\n' >> "$WORK/hot-calls"; _cr_active_file_real286 "$@"; }
_cr_proc_start() { printf '_cr_proc_start\n' >> "$WORK/hot-calls"; _cr_proc_start_real286 "$@"; }
cam_bg_checker_records() { printf 'cam_bg_checker_records\n' >> "$WORK/hot-calls"; cam_bg_checker_records_real286 "$@"; }
hot_path=$PATH
PATH="$WORK/catstub:$WORK/mkdirstub:$PATH"
expect_rc 1 cam_monitor_control_iteration monitor_config_reload
PATH=$hot_path
eval "$(declare -f _cr_owner_file_real286 | sed '1s/_cr_owner_file_real286/_cr_owner_file/')"
eval "$(declare -f _cr_pending_file_real286 | sed '1s/_cr_pending_file_real286/_cr_pending_file/')"
eval "$(declare -f _cr_active_file_real286 | sed '1s/_cr_active_file_real286/_cr_active_file/')"
eval "$(declare -f _cr_proc_start_real286 | sed '1s/_cr_proc_start_real286/_cr_proc_start/')"
eval "$(declare -f cam_bg_checker_records_real286 | sed '1s/cam_bg_checker_records_real286/cam_bg_checker_records/')"
[ ! -s "$WORK/hot-calls" ] || fail "warm monitor iteration still forks helpers: $(sort "$WORK/hot-calls" | uniq -c | tr '\n' ' ')"
hot_boot_cats=$(grep -Fc "$PIM_CAMERA_BOOT_ID_FILE" "$WORK/cat-calls" 2>/dev/null || true)
[ "$hot_boot_cats" -eq 0 ] || fail "warm monitor iteration execs cat on the boot id $hot_boot_cats time(s)"
hot_proc_cats=$(grep -Fc "$PIM_CAMERA_PROC_ROOT/" "$WORK/cat-calls" 2>/dev/null || true)
[ "$hot_proc_cats" -eq 0 ] || fail "warm monitor iteration execs cat on /proc stat $hot_proc_cats time(s)"
hot_mkdirs=$(grep -Fc "$PIM_CAMERA_RUN_DIR" "$WORK/mkdir-calls" 2>/dev/null || true)
[ "$hot_mkdirs" -eq 0 ] || fail "warm monitor iteration execs mkdir on the existing run dir $hot_mkdirs time(s)"
# 데몬 루프가 jq 없이 lifecycle 을 볼 수 있게 반복마다 내놓는다(#192 의 DEGRADED 주기 재시도가 읽는다).
[ "${PIM_CAMERA_MONITOR_LIFECYCLE:-}" = ACTIVE ] || fail "monitor iteration exposed lifecycle [${PIM_CAMERA_MONITOR_LIFECYCLE:-}] instead of ACTIVE"
owner=$(cat "$PIM_CAMERA_RUN_DIR/owner.json")
stopping=$("$PIM_CAMERA_REAL_JQ" -c '.lifecycle="STOPPING" | .updated_at=(now|floor)' <<<"$owner")
_cr_atomic_write "$PIM_CAMERA_RUN_DIR/owner.json" "$stopping"
expect_rc 1 cam_monitor_control_iteration monitor_config_reload
[ "$PIM_CAMERA_MONITOR_STOPPING" -eq 1 ] || fail 'warm monitor cache hid ACTIVE to STOPPING transition'
[ "${PIM_CAMERA_MONITOR_LIFECYCLE:-}" = STOPPING ] || fail "monitor iteration exposed lifecycle [${PIM_CAMERA_MONITOR_LIFECYCLE:-}] instead of STOPPING"
transition_jq_spawns=$(wc -l < "$PIM_CAMERA_JQ_LOG")
[ "$transition_jq_spawns" -eq $((cold_jq_spawns + 1)) ] || fail 'owner transition did not trigger exactly one lifecycle reparse'

echo '=== warm liveness guard rechecks comparison inputs and process identity ==='
for owner_var in PIM_CAMERA_OWNER_BOOT_ID PIM_CAMERA_OWNER_INVOCATION PIM_CAMERA_OWNER_PID PIM_CAMERA_OWNER_PROC_START_TIME PIM_CAMERA_OWNER_TOKEN PIM_CAMERA_OWNER_CREATED_AT; do
    reset_case; owner_at ACTIVE
    expect_rc 0 _cl_active_guard
    printf -v "$owner_var" '%s-rolled' "${!owner_var}"
    expect_rc 69 _cl_active_guard
done
reset_case; owner_at ACTIVE
expect_rc 0 _cl_active_guard
fake_stat 222
expect_rc 69 _cl_active_guard

reset_case; owner_at ACTIVE
active_owner=$(cat "$PIM_CAMERA_RUN_DIR/owner.json")
stopping_owner=$("$PIM_CAMERA_REAL_JQ" -c '.lifecycle="STOPPING" | .updated_at=(now|floor)' <<<"$active_owner")
_cr_atomic_write "$PIM_CAMERA_RUN_DIR/owner.json" "$active_owner"$'\n'"$stopping_owner"
expect_rc 69 _cl_active_guard

echo '=== warm runtime app cache follows atomic runtime replacement ==='
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
expect_rc 0 cam_liveness_tick
runtime=$("$PIM_CAMERA_REAL_JQ" -c '.VHL_CAM.app="streamApp"' "$PIM_CAMERA_RUNTIME_JSON")
_cr_atomic_write "$PIM_CAMERA_RUNTIME_JSON" "$runtime"
printf 'vcm\nPIMCAM\n' > "$WORK/procs"
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick
grep -Fqx 'pgrep:-x PIMCAM' "$PIM_CAMERA_CALL_LOG" || fail 'warm runtime app cache hid atomic app replacement'
! grep -Fqx 'pgrep:-x gstApp' "$PIM_CAMERA_CALL_LOG" || fail 'warm runtime app cache reused stale app after replacement'

echo '=== warm process identity cache avoids periodic pgrep and follows replacement ==='
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
export PIM_CAMERA_TEST_VCM_PID=5001 PIM_CAMERA_TEST_GSTAPP_PID=5002
fake_named_process 5001 vcm 211
fake_named_process 5002 gstApp 212
expect_rc 0 cam_liveness_tick
[ "$(count_log 'pgrep:-x vcm')" -eq 1 ] || fail 'cold VCM lookup did not use pgrep exactly once'
[ "$(count_log 'pgrep:-x gstApp')" -eq 1 ] || fail 'cold gstApp lookup did not use pgrep exactly once'
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick
! grep -q '^pgrep:' "$PIM_CAMERA_CALL_LOG" || fail 'warm process identity cache repeated pgrep'
fake_named_process 5002 gstApp 313
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick
! grep -Fqx 'pgrep:-x vcm' "$PIM_CAMERA_CALL_LOG" || fail 'unchanged VCM identity repeated pgrep'
[ "$(count_log 'pgrep:-x gstApp')" -eq 1 ] || fail 'changed gstApp identity was not rediscovered exactly once'
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick
! grep -q '^pgrep:' "$PIM_CAMERA_CALL_LOG" || fail 'replacement process identity was not cached'

echo '=== vanished cached process is diagnosed without stderr noise ==='
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
export PIM_CAMERA_TEST_VCM_PID=5201 PIM_CAMERA_TEST_GSTAPP_PID=5202
fake_named_process 5201 vcm 511
fake_named_process 5202 gstApp 512
expect_rc 0 cam_liveness_tick
# The monitored process dies: its /proc entry disappears and pgrep stops finding
# it, while the identity cache still holds the old pid.  The verdict must stay
# correct and the probe must not reach the real stderr, because this repeats on
# every monitor tick for as long as the process stays down - exactly the journal
# an operator would be reading during that incident.
rm -rf "$PIM_CAMERA_PROC_ROOT/5201"
printf 'gstApp\n' > "$WORK/procs"
set +e
_cl_process_status vcm 2> "$WORK/vanished-stderr"
vanished_rc=$?
set -e
[ "$vanished_rc" -eq 1 ] || fail "vanished cached process returned rc=$vanished_rc, expected 1"
[ ! -s "$WORK/vanished-stderr" ] || fail "vanished cached process leaked stderr: $(cat "$WORK/vanished-stderr")"
echo '=== BG checker liveness: detect, bound the retry, and reject impostors ==='
# The camera app stays alive throughout; only BG changes.  Before this branch the
# tick returned as soon as the app was found alive, so BG was never examined.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"

# (1) BG running normally: no restart, no log line.
fake_bg_process 6001
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(count_log "$BG_START")" -eq 0 ] || fail 'healthy BG was restarted'
[ "$(action_log_count 'BG checker absent')" -eq 0 ] || fail 'healthy BG logged an absence'

# The candidate scan runs on every tick, so it must not exec a helper per
# candidate: cam_process_start_time used to pay one cat for each.  Only this
# scan is asserted - the boot-id and owner-stat cats predate this branch and run
# whether or not BG is checked.
bg_cat_path=$PATH
PATH="$WORK/catstub:$PATH"
: > "$WORK/cat-calls"
expect_rc 0 cam_liveness_tick; bg_settle
PATH=$bg_cat_path
bg_scan_cats=$(grep -Fc "$PIM_CAMERA_PROCESS_ROOT/" "$WORK/cat-calls" 2>/dev/null || true)
[ "$bg_scan_cats" -eq 0 ] || fail "the BG candidate scan execs cat $bg_scan_cats time(s) per tick"

# (2) BG killed on its own while the app is alive: restarted exactly once.
rm -rf "${PIM_CAMERA_PROCESS_ROOT:?}/6001"
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(count_log "$BG_START")" -eq 1 ] || fail 'BG alone-termination was not restarted exactly once'
[ "$(bg_candidate_count)" -eq 1 ] || fail 'restart did not leave exactly one BG'
[ "$(action_log_count 'BG checker absent')" -eq 1 ] || fail 'absence transition was not logged once'

# (3) Next tick sees it present, says so once, and stays quiet after that.
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(count_log "$BG_START")" -eq 0 ] || fail 'present BG was restarted again'
[ "$(action_log_count 'present again')" -eq 1 ] || fail 'recovery was not logged once'
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(action_log_count 'present again')" -eq 1 ] || fail 'recovery was logged again on a quiet tick'

# (4) A BG that can never come up must not be retried forever, and the tick must
# not stall: the launch is fire-and-forget, so five ticks stay far under the
# start-wait timeout and stop attempting after the cap.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
export PIM_CAMERA_BG_CHECKER="$WORK/stub/bg_dead.sh"
export PIM_CAMERA_LIVENESS_BG_RESTART_ATTEMPTS=3
bg_started=$(date +%s)
for _ in 1 2 3 4 5; do expect_rc 0 cam_liveness_tick; bg_settle; done
bg_elapsed=$(( $(date +%s) - bg_started ))
[ "$(count_log "$BG_START")" -eq 3 ] || fail "unbounded BG retry: $(count_log "$BG_START") attempts instead of 3"
[ "$bg_elapsed" -lt 10 ] || fail "five ticks took ${bg_elapsed}s; the tick is stalling on the BG start wait"
[ "$(action_log_count 'not retrying until it reappears')" -eq 1 ] || fail 'giving up was not reported exactly once'
[ "$(action_log_count 'BG checker absent')" -eq 1 ] || fail 'sustained absence logged more than once'

# (5) Once BG comes back the budget resets and recovery is possible again.
fake_bg_process 6031
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick; bg_settle
rm -rf "${PIM_CAMERA_PROCESS_ROOT:?}/6031"
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(count_log "$BG_START")" -eq 1 ] || fail 'the attempt budget did not reset after BG reappeared'
export PIM_CAMERA_BG_CHECKER="$WORK/stub/bg_checker.sh"
export PIM_CAMERA_LIVENESS_BG_RESTART_ATTEMPTS=3

# (6) The owner guard must refuse the launch, and the suite must notice if it stops.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
: > "$PIM_CAMERA_CALL_LOG"
PIM_CAMERA_TEST_OWNER_ROLLOVER=liveness_bg expect_rc 0 cam_liveness_tick; bg_settle
[ "$(count_log "$BG_START")" -eq 0 ] || fail 'BG was launched under a rolled-over owner'
reject_effects 'bg-owner-rollover'

# (7) Duplicate valid candidates are still one BG: no restart.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
fake_bg_process 6011 771
fake_bg_process 6012 772 4 bare
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(count_log "$BG_START")" -eq 0 ] || fail 'duplicate BG candidates triggered a restart'

# (8) Impostors are not BG: another script under the same shell, and a
# non-numeric delay.  Both mean BG is absent, so exactly one restart.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
fake_bg_process 6021 773 4 other
fake_bg_process 6022 774 4 nodelay
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(count_log "$BG_START")" -eq 1 ] || fail 'impostor processes were accepted as a live BG'

# (9) The delay is only needed to relaunch BG, so a .VHL_CAM.app_delay the
# runtime validator accepts but cam_runtime_app_delay rejects must not stop the
# tick from noticing that the camera app itself is gone.
reset_case; owner_at ACTIVE; prepare_gst_missing 4
odd_delay=$("$PIM_CAMERA_REAL_JQ" -c '.VHL_CAM.app_delay="4s"' "$PIM_CAMERA_RUNTIME_JSON")
_cr_atomic_write "$PIM_CAMERA_RUNTIME_JSON" "$odd_delay"
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick
[ "$(count_log request:gstapp_restart)" -eq 1 ] || fail 'a non-integer app_delay suppressed gstApp recovery'

# (10) A refused launch must not spend an attempt. Lock contention and a lease
# appearing mid-tick are transient, so counting them would retire BG recovery
# for good over something that never ran.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
export PIM_CAMERA_LIVENESS_BG_RESTART_ATTEMPTS=3
eval "$(declare -f cam_liveness_restart_bg | sed '1s/cam_liveness_restart_bg/bg_restart_real/')"
cam_liveness_restart_bg() { return 75; }
for _ in 1 2 3 4 5; do expect_rc 0 cam_liveness_tick; bg_settle; done
[ "$(action_log_count 'not retrying until it reappears')" -eq 0 ] || fail 'refused launches burned the restart budget'
# The absence is one transition however many launches were refused: the counter
# stays at zero on this path, so it cannot double as the already-said-it flag.
[ "$(action_log_count 'BG checker absent')" -eq 1 ] || fail "five refused ticks announced the absence $(action_log_count 'BG checker absent') times"

eval "$(declare -f bg_restart_real | sed '1s/bg_restart_real/cam_liveness_restart_bg/')"
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(count_log "$BG_START")" -eq 1 ] || fail 'the restart budget did not survive the refusals'

# (11) Giving up must not be terminal for the life of the daemon: an invalid
# runtime is exactly what makes BG exit 64, so a replaced runtime re-arms it.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
export PIM_CAMERA_BG_CHECKER="$WORK/stub/bg_dead.sh"
export PIM_CAMERA_LIVENESS_BG_RESTART_ATTEMPTS=2
for _ in 1 2 3; do expect_rc 0 cam_liveness_tick; bg_settle; done
[ "$(count_log "$BG_START")" -eq 2 ] || fail "give-up cap ignored: $(count_log "$BG_START") attempts instead of 2"
[ "$(action_log_count 'not retrying until it reappears')" -eq 1 ] || fail 'giving up was not reported exactly once'
: > "$PIM_CAMERA_CALL_LOG"
rearmed=$("$PIM_CAMERA_REAL_JQ" -c --argjson d "$BG_REARM_DELAY" '.VHL_CAM.app_delay=$d' "$PIM_CAMERA_RUNTIME_JSON")
_cr_atomic_write "$PIM_CAMERA_RUNTIME_JSON" "$rearmed"
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(count_log "start:bg $BG_REARM_DELAY")" -eq 1 ] || fail 'a replaced runtime did not re-arm the BG restart budget'
export PIM_CAMERA_BG_CHECKER="$WORK/stub/bg_checker.sh"
export PIM_CAMERA_LIVENESS_BG_RESTART_ATTEMPTS=3

# (12) A refusal that repeats identically every tick must still be bounded.
# camera_runtime_config.py imposes nothing on .VHL_CAM.app_delay, so a value it
# accepts can fail cam_runtime_app_delay on every call; the cost must not grow
# with the tick count, because the monitor loop ticks every two seconds.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
export PIM_CAMERA_LIVENESS_BG_RESTART_ATTEMPTS=3
permanent=$("$PIM_CAMERA_REAL_JQ" -c '.VHL_CAM.app_delay="4s"' "$PIM_CAMERA_RUNTIME_JSON")
_cr_atomic_write "$PIM_CAMERA_RUNTIME_JSON" "$permanent"
: > "$PIM_CAMERA_JQ_LOG"
for _ in $(seq 1 10); do expect_rc 0 cam_liveness_tick; bg_settle; done
bg_jq_10=$(wc -l < "$PIM_CAMERA_JQ_LOG")
bg_warn_10=$(action_log_count 'BG checker absent')
for _ in $(seq 1 30); do expect_rc 0 cam_liveness_tick; bg_settle; done
bg_jq_40=$(wc -l < "$PIM_CAMERA_JQ_LOG")
# The cost must not grow with the tick count. Whatever the first ticks spend on
# resolving the replaced runtime, the next thirty must add nothing.
[ "$bg_jq_40" -eq "$bg_jq_10" ] || fail "a permanently refused BG restart keeps spending jq: $bg_jq_10 after 10 ticks, $bg_jq_40 after 40"
[ "$bg_jq_10" -le $((3 + 3)) ] || fail "the first ten ticks spent $bg_jq_10 jq; at most three restart attempts plus the runtime reload were expected"
[ "$bg_warn_10" -eq 1 ] || fail "the absence warning was repeated: $bg_warn_10 lines over 10 ticks"
[ "$(action_log_count 'BG checker absent')" -eq 1 ] || fail "the absence warning came back over the next thirty ticks"
[ "$(action_log_count 'not retrying until it reappears')" -eq 1 ] || fail 'a permanent refusal never reached the give-up log'
[ "$(count_log "$BG_START")" -eq 0 ] || fail 'BG was launched despite an unresolvable delay'

# (13) A BG scan that cannot be inspected is not a camera liveness failure: the
# monitor turns a non-zero tick rc into an error line on every two-second tick.
# The scan runs only while no BG is remembered (#286), so the error is planted
# before the first tick; once a live BG is remembered the scan is not consulted.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
fake_bg_process 6041
touch "$PIM_CAMERA_PROCESS_ROOT/.inspect_error"
for _ in 1 2 3 4 5; do expect_rc 0 cam_liveness_tick; bg_settle; done
[ "$(action_log_count 'could not be inspected')" -eq 1 ] || fail "the scan error was reported $(action_log_count 'could not be inspected') times over 5 ticks"
rm -f "$PIM_CAMERA_PROCESS_ROOT/.inspect_error"
expect_rc 0 cam_liveness_tick; bg_settle
touch "$PIM_CAMERA_PROCESS_ROOT/.inspect_error"
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(action_log_count 'could not be inspected')" -eq 1 ] || fail 'a remembered live BG still consulted the uninspectable scan'
[ "$(count_log "$BG_START")" -eq 0 ] || fail 'a remembered live BG was restarted'
rm -f "$PIM_CAMERA_PROCESS_ROOT/.inspect_error"

# (14) A later tick re-checks only the BG the scan remembered and does not scan
# /proc again (#286): the scan opens every /proc entry, about 90 ms of CPU per
# tick on the board.  The re-check needs the same argv and start time, so a
# recycled pid or a process that exec'd into another program is scanned again.
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"
fake_bg_process 6051
eval "$(declare -f cam_bg_checker_records | sed '1s/cam_bg_checker_records/bg_scan_real286/')"
cam_bg_checker_records() { printf 'scan\n' >> "$WORK/bg-scans"; bg_scan_real286 "$@"; }
: > "$WORK/bg-scans"
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(wc -l < "$WORK/bg-scans")" -eq 1 ] || fail 'the first tick did not scan for BG exactly once'
: > "$WORK/bg-scans"
expect_rc 0 cam_liveness_tick; bg_settle
[ ! -s "$WORK/bg-scans" ] || fail "a tick with the remembered BG still alive scanned /proc $(wc -l < "$WORK/bg-scans") time(s)"
# Same pid, new start time: a recycled pid.  It still matches the checker, so the
# scan finds it present - no restart - but only after looking again.
{ printf '%s (bash) S' 6051; for _ in $(seq 1 18); do printf ' 0'; done; printf ' %s 0 0\n' 778; } > "$PIM_CAMERA_PROCESS_ROOT/6051/stat"
: > "$WORK/bg-scans"; : > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick; bg_settle
[ "$(wc -l < "$WORK/bg-scans")" -eq 1 ] || fail 'a changed start time on the remembered pid did not trigger a scan'
[ "$(count_log "$BG_START")" -eq 0 ] || fail 'a scanned live BG was restarted'
# Same pid and start time, other program: what an exec looks like.  That is not
# BG, so the scan finds none and BG is restarted once.
printf '/bin/bash\0%s\0%s\0' "$WORK/stub/not_the_bg.sh" 4 > "$PIM_CAMERA_PROCESS_ROOT/6051/cmdline"
: > "$WORK/bg-scans"; : > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick; bg_settle
[ -s "$WORK/bg-scans" ] || fail 'a changed argv on the remembered pid did not trigger a scan'
[ "$(count_log "$BG_START")" -eq 1 ] || fail 'a remembered pid running another program was still taken for BG'
eval "$(declare -f bg_scan_real286 | sed '1s/bg_scan_real286/cam_bg_checker_records/')"

echo '=== loop-path helpers give what the originals gave through $(…) (#286) ==='
saved_run_dir=$PIM_CAMERA_RUN_DIR
new=''
for PIM_CAMERA_RUN_DIR in "$saved_run_dir" '/a b/c' '/x%sy' '/t/' 'rel/dir'; do
    for helper in owner pending active; do
        old=$("_cr_${helper}_file")
        "_cr_${helper}_file_into" new
        [ "$old" = "$new" ] || fail "_cr_${helper}_file_into gave [$new] instead of [$old] for run dir [$PIM_CAMERA_RUN_DIR]"
    done
done
PIM_CAMERA_RUN_DIR=$saved_run_dir
saved_proc_root=$PIM_CAMERA_PROC_ROOT
PIM_CAMERA_PROC_ROOT="$WORK/proc286"
rm -rf "$PIM_CAMERA_PROC_ROOT"
mk_stat286() { mkdir -p "$PIM_CAMERA_PROC_ROOT/$1"; printf '%b' "$2" > "$PIM_CAMERA_PROC_ROOT/$1/stat"; }
fields286=' 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0'
mk_stat286 100 "100 (bash) S$fields286 555 0 0\n"
mk_stat286 101 "101 (a) b) c) S$fields286 556 0 0\n"
mk_stat286 102 "102 (x\ny) S$fields286 557 0 0\n"
mk_stat286 103 "103 (my (app)) S$fields286 558 0 0"
mk_stat286 104 "104 (short) S 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0\n"
mk_stat286 105 ''
mk_stat286 106 "106 (two  spaces) R$fields286 559 0 0\n\n"
for pid in 100 101 102 103 104 105 106 999; do
    old_rc=0; old=$(_cr_proc_start "$pid") || old_rc=$?
    new_rc=0; _cr_proc_start_into new "$pid" || new_rc=$?
    [ "$old" = "$new" ] && [ "$old_rc" -eq "$new_rc" ] || fail "_cr_proc_start_into pid $pid gave [$new] rc=$new_rc, the original [$old] rc=$old_rc"
done
# With a tab-only IFS both fail to split the same way (the daemon's trap restores IFS).
old_rc=0; old=$(IFS=$'\t'; _cr_proc_start 100) || old_rc=$?
tab_new=$(IFS=$'\t'; rc=0; _cr_proc_start_into new 100 || rc=$?; printf '%s|%s' "$rc" "$new")
[ "$tab_new" = "$old_rc|$old" ] || fail "tab IFS: _cr_proc_start_into gave [$tab_new], the original [$old_rc|$old]"
PIM_CAMERA_PROC_ROOT=$saved_proc_root
# The guard reads the boot id as $(cat) did: missing or unreadable is 69, every
# trailing newline is dropped, and the value is still compared with the owner's.
for variant in nl nonl many missing dir other empty; do
    reset_case; owner_at ACTIVE
    case $variant in
        nl) printf 'boot-a\n' > "$PIM_CAMERA_BOOT_ID_FILE"; want=0 ;;
        nonl) printf 'boot-a' > "$PIM_CAMERA_BOOT_ID_FILE"; want=0 ;;
        many) printf 'boot-a\n\n\n' > "$PIM_CAMERA_BOOT_ID_FILE"; want=0 ;;
        missing) rm -f "$PIM_CAMERA_BOOT_ID_FILE"; want=69 ;;
        dir) rm -f "$PIM_CAMERA_BOOT_ID_FILE"; mkdir "$PIM_CAMERA_BOOT_ID_FILE"; want=69 ;;
        other) printf 'boot-b\n' > "$PIM_CAMERA_BOOT_ID_FILE"; want=69 ;;
        empty) : > "$PIM_CAMERA_BOOT_ID_FILE"; want=69 ;;
    esac
    expect_rc "$want" _cl_active_guard
    if [ -d "$PIM_CAMERA_BOOT_ID_FILE" ]; then rmdir "$PIM_CAMERA_BOOT_ID_FILE"; fi
done

echo '=== injected runtime validator remains nounset-safe ==='
bash -eu -c '
    cam_owner_assert() { :; }
    cam_validate_runtime() { :; }
    cam_mark_degraded() { :; }
    source "$PIM_LIB/cam_liveness.sh"
    _cl_active_guard() { :; }
    _cl_handle_operation_flags() { :; }
    _cl_ord_status() { :; }
    _cl_process_status() { :; }
    cam_runtime_app() { printf "gstApp\n"; }
    cam_runtime_app_delay() { printf "gstApp\t4\n"; }
    # The stubbed cam_validate_runtime above suppresses the cam_recovery_actions.sh
    # source guard, so the BG helpers the tick now reaches must be stubbed too,
    # exactly as cam_runtime_app and _cl_ord_status already are.
    cam_bg_checker_path() { printf "%s\n" "$PIM_BIN/BG_Check_for_pim.sh"; }
    cam_bg_checker_present() { :; }
    cam_liveness_tick
'

echo '=== non-active, stale, quiesced, leased, and invalid guards ==='
for guard_rc in 69 70 75; do
    reset_case; owner_at ACTIVE
    expect_rc "$guard_rc" force_tick_guard_rc "$guard_rc"
    reject_effects "guard-rc-$guard_rc"
done
for lifecycle in STARTING APPLYING_CONFIG RECOVERING STOPPING DEGRADED; do
    reset_case; owner_at "$lifecycle"; cam_liveness_tick || :; reject_effects "$lifecycle"
done
reset_case; owner_at ACTIVE; fake_stat 222; cam_liveness_tick || :; reject_effects stale-owner
reset_case; owner_at ACTIVE; cam_liveness_quiesce; cam_liveness_tick || :; reject_effects quiesced
for lease in pending active; do
    reset_case; owner_at ACTIVE; mkdir -p "$PIM_CAMERA_RUN_DIR/recovery"; printf '{}\n' > "$PIM_CAMERA_RUN_DIR/recovery/$lease.json"; cam_liveness_tick || :; reject_effects "$lease-lease"
done
reset_case; owner_at ACTIVE; printf '{bad runtime}\n' > "$PIM_CAMERA_RUNTIME_JSON"; cam_liveness_tick || :; reject_effects invalid-runtime
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"; export ORD_STATE=unknown
cam_liveness_tick || :; reject_effects ord-inspection-error
reset_case; owner_at ACTIVE; printf 'gstApp\n' > "$WORK/procs"; export PIM_CAMERA_PGREP_ERROR=vcm
cam_liveness_tick || :; reject_effects vcm-inspection-error

echo '=== exact ORD and VCM restart boundaries ==='
for effect in ord vcm request; do
    reset_case; owner_at ACTIVE
    case "$effect" in
        ord) printf 'vcm\ngstApp\n' > "$WORK/procs"; export ORD_STATE=inactive ;;
        vcm) printf 'gstApp\n' > "$WORK/procs" ;;
        request) prepare_gst_missing 0 ;;
    esac
    owner_created_at=$(jq -r .created_at "$PIM_CAMERA_RUN_DIR/owner.json")
    runtime_before=$(fingerprint "$PIM_CAMERA_RUNTIME_JSON")
    state_before=$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")
    PIM_CAMERA_TEST_OWNER_ROLLOVER="liveness_$effect" expect_rc 69 cam_liveness_tick
    [ "$(jq -r .created_at "$PIM_CAMERA_RUN_DIR/owner.json")" -eq $((owner_created_at + 1)) ] || fail "$effect race did not exercise created_at rollover"
    [ "$runtime_before" = "$(fingerprint "$PIM_CAMERA_RUNTIME_JSON")" ] || fail "$effect owner race mutated runtime"
    [ "$state_before" = "$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")" ] || fail "$effect owner race mutated state"
    [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/pending.json" ] && [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/active.json" ] || fail "$effect owner race created a lease"
    reject_effects "$effect-created-at-race"
done

for owner_field in boot_id invocation_id pid proc_start_time token created_at; do
    reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"; export ORD_STATE=inactive
    owner_field_before=$(jq -c --arg key "$owner_field" '.[$key]' "$PIM_CAMERA_RUN_DIR/owner.json")
    runtime_before=$(fingerprint "$PIM_CAMERA_RUNTIME_JSON")
    state_before=$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")
    PIM_CAMERA_TEST_OWNER_ROLLOVER=liveness_ord PIM_CAMERA_TEST_OWNER_ROLLOVER_FIELD="$owner_field" expect_rc 69 cam_liveness_tick
    owner_field_after=$(jq -c --arg key "$owner_field" '.[$key]' "$PIM_CAMERA_RUN_DIR/owner.json")
    [ "$owner_field_before" != "$owner_field_after" ] || fail "$owner_field rollover hook did not mutate the immutable tuple"
    [ "$runtime_before" = "$(fingerprint "$PIM_CAMERA_RUNTIME_JSON")" ] || fail "$owner_field owner race mutated runtime"
    [ "$state_before" = "$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")" ] || fail "$owner_field owner race mutated state"
    [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/pending.json" ] && [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/active.json" ] || fail "$owner_field owner race created a lease"
    reject_effects "$owner_field-immutable-race"
done

reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"; export ORD_STATE=inactive
cam_liveness_tick
[ "$(count_log restart:ord-operate.service)" -eq 1 ] || fail 'inactive ORD was not restarted exactly once'
! grep -q '^start:vcm$\|^request:' "$PIM_CAMERA_CALL_LOG" || fail 'ORD restart touched another consumer'

reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"; export ORD_STATE=failed
cam_liveness_tick
[ "$(count_log restart:ord-operate.service)" -eq 1 ] || fail 'failed ORD was not restarted exactly once'
! grep -q '^start:vcm$\|^request:' "$PIM_CAMERA_CALL_LOG" || fail 'failed ORD restart touched another consumer'

reset_case; owner_at ACTIVE; printf 'gstApp\n' > "$WORK/procs"
cam_liveness_tick
for _ in 1 2 3 4 5; do grep -q '^start:vcm$' "$PIM_CAMERA_CALL_LOG" && break; /bin/sleep 0.05; done
grep -q '^start:vcm$' "$PIM_CAMERA_CALL_LOG" || fail 'missing VCM was not started through its exact launcher'
! grep -q '^restart:' "$PIM_CAMERA_CALL_LOG" || fail 'VCM restart touched ORD'

echo '=== a revived VCM is not counted as pending work by the ordered stop ==='
# The shipped vcm stub exits immediately, so it never leaves a job behind and
# cannot show this.  A real vcm stays running, and `exec` does not end the job,
# so undisowned it would be a job of this shell for its whole life and
# cam_liveness_wait_for_work would time out at 75 - aborting the ordered stop
# before cam_liveness_stop_managed.
reset_case; owner_at ACTIVE; printf 'gstApp\n' > "$WORK/procs"
cat > "$WORK/stub/vcm" <<'SH'
#!/bin/sh
printf 'start:vcm\n' >> "$PIM_CAMERA_CALL_LOG"
printf 'vcm\n' >> "$WORK/procs"
echo $$ > "$WORK/resident-vcm.pid"
exec /bin/sleep 30
SH
chmod +x "$WORK/stub/vcm"
rm -f "$WORK/resident-vcm.pid"
cam_liveness_tick
for _ in $(seq 1 200); do [ -s "$WORK/resident-vcm.pid" ] && break; /bin/sleep 0.02; done
[ -s "$WORK/resident-vcm.pid" ] || fail 'the resident VCM stub never started; the case would prove nothing'
resident_vcm=$(cat "$WORK/resident-vcm.pid")
[ -e "/proc/$resident_vcm" ] || fail 'the resident VCM stub exited; the case would prove nothing'
vcm_prev_wait=$PIM_CAMERA_STOP_WAIT_SEC
export PIM_CAMERA_STOP_WAIT_SEC=0
expect_rc 0 cam_liveness_wait_for_work
export PIM_CAMERA_STOP_WAIT_SEC=$vcm_prev_wait
kill "$resident_vcm" 2>/dev/null || :
for _ in $(seq 1 200); do [ -e "/proc/$resident_vcm" ] || break; /bin/sleep 0.02; done
cat > "$WORK/stub/vcm" <<'SH'
#!/bin/sh
printf 'start:vcm\n' >> "$PIM_CAMERA_CALL_LOG"
[ "$VCM_START_RC" -eq 0 ] || exit "$VCM_START_RC"
printf 'vcm\n' >> "$WORK/procs"
exit 0
SH
chmod +x "$WORK/stub/vcm"

echo '=== VCM crosses launch readiness while the parent retains the lock ==='
reset_case; owner_at ACTIVE; printf 'gstApp\n' > "$WORK/procs"
rm -f "$WORK/vcm-hook-ready" "$WORK/vcm-hook-release"
export PIM_CAMERA_TEST_VCM_PRE_EXEC_HOOK="$WORK/stub/vcm-pre-exec"
sleep() { /bin/sleep "$@"; }
cam_liveness_tick & vcm_tick_pid=$!
for _ in $(seq 1 100); do [ ! -e "$WORK/vcm-hook-ready" ] || break; /bin/sleep 0.01; done
[ -e "$WORK/vcm-hook-ready" ] || { wait "$vcm_tick_pid" 2>/dev/null || :; fail 'VCM pre-exec boundary hook was not reached'; }
expect_rc 75 cam_owner_set_lifecycle STOPPING
[ "$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")" = ACTIVE ] || fail 'STOPPING crossed the parent-held VCM launch lock'
: > "$WORK/vcm-hook-release"
wait "$vcm_tick_pid"
unset -f sleep
cam_owner_set_lifecycle STOPPING
printf 'stopping-durable\n' >> "$PIM_CAMERA_CALL_LOG"
start_line=$(grep -n '^start:vcm$' "$PIM_CAMERA_CALL_LOG" | cut -d: -f1)
stop_line=$(grep -n '^stopping-durable$' "$PIM_CAMERA_CALL_LOG" | cut -d: -f1)
[ -n "$start_line" ] && [ "$start_line" -lt "$stop_line" ] || fail 'STOPPING became durable before VCM crossed exec'
unset PIM_CAMERA_TEST_VCM_PRE_EXEC_HOOK

echo '=== guarded VCM startup tolerates target latency by default ==='
reset_case; owner_at ACTIVE; printf 'gstApp\n' > "$WORK/procs"
slow_vcm_rc=0
(
    unset PIM_CAMERA_LIVENESS_START_WAIT_SEC
    # shellcheck source=/dev/null
    source "$LIVENESS"
    export PIM_CAMERA_TEST_VCM_PRE_EXEC_HOOK="$WORK/stub/vcm-slow-pre-exec"
    sleep() { /bin/sleep "$@"; }
    tick_rc=0
    cam_liveness_tick || tick_rc=$?
    wait || :
    exit "$tick_rc"
) || slow_vcm_rc=$?
slow_vcm_lifecycle=$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")
if [ "$slow_vcm_rc" -ne 0 ] || [ "$slow_vcm_lifecycle" != ACTIVE ]; then
    printf 'VCM_START_WAIT_RED: rc=%s lifecycle=%s\n' "$slow_vcm_rc" "$slow_vcm_lifecycle" >&2
    fail 'guarded VCM startup exceeded the default liveness wait'
fi
grep -q '^start:vcm$' "$PIM_CAMERA_CALL_LOG" || fail 'guarded VCM did not become visible within the default wait'

echo '=== ORD and VCM start failure degrade only their target ==='
reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"; export ORD_STATE=inactive ORD_RESTART_RC=23
PIM_CAMERA_TEST_OWNER_ROLLOVER=liveness_degraded expect_rc 69 cam_liveness_tick
[ ! -e "$PIM_CAMERA_STATE_DIR/service-state.json" ] || fail 'owner rollover before degraded mutation wrote service state'
[ "$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")" = ACTIVE ] || fail 'owner rollover before degraded mutation changed lifecycle'
! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'owner rollover before degraded mutation requested recovery'

reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"; export ORD_STATE=inactive ORD_RESTART_RC=23
printf '{malformed service state}\n' > "$PIM_CAMERA_STATE_DIR/service-state.json"
malformed_service_before=$(fingerprint "$PIM_CAMERA_STATE_DIR/service-state.json")
expect_rc 70 cam_liveness_tick
[ "$malformed_service_before" = "$(fingerprint "$PIM_CAMERA_STATE_DIR/service-state.json")" ] || fail 'malformed service-state inspection was overwritten'
[ "$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")" = ACTIVE ] || fail 'malformed service-state inspection degraded owner'

reset_case; owner_at ACTIVE; printf 'vcm\ngstApp\n' > "$WORK/procs"; export ORD_STATE=inactive ORD_RESTART_RC=23
expect_rc 23 cam_liveness_tick
jq -e '.degraded_target=="ord" and .degraded_reason=="liveness_start_failed"' "$PIM_CAMERA_STATE_DIR/service-state.json" >/dev/null || fail 'ORD failure did not persist exact degraded target'
reject_effects_without_restarts=$(grep '^request:' "$PIM_CAMERA_CALL_LOG" 2>/dev/null || true); [ -z "$reject_effects_without_restarts" ] || fail 'ORD failure requested camera recovery'

reset_case; owner_at ACTIVE; printf 'gstApp\n' > "$WORK/procs"; export PIM_CAMERA_VCM_COMMAND=missing-vcm-command
expect_rc 127 cam_liveness_tick
jq -e '.degraded_target=="vcm" and .degraded_reason=="liveness_start_failed"' "$PIM_CAMERA_STATE_DIR/service-state.json" >/dev/null || fail 'VCM failure did not persist exact degraded target'
! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'VCM failure requested camera recovery'

reset_case; owner_at ACTIVE; printf 'gstApp\n' > "$WORK/procs"; export VCM_START_RC=23
expect_rc 1 cam_liveness_tick
jq -e '.degraded_target=="vcm" and .degraded_reason=="liveness_start_failed"' "$PIM_CAMERA_STATE_DIR/service-state.json" >/dev/null || fail 'immediate VCM exit was not degraded'
! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'immediate VCM exit requested camera recovery'

echo '=== gstApp gates, exact process match, and persistent threshold ==='
reset_case; owner_at ACTIVE
printf 'vcm\n' > "$WORK/procs"
touch "$PIM_CAMERA_DEVICE_ROOT/video3"
runtime_loss_id=$(cam_request_submit gstapp_restart liveness 'runtime directory predecessor')
cam_request_claim
cam_request_transition QUIESCING
cam_request_transition RUNNING
cam_action_counter_begin gstapp_restart "$runtime_loss_id"
fake_stat 222
expect_rc 0 cam_owner_create "$DAEMON_PID"
runtime_loss_history="$PIM_CAMERA_STATE_DIR/recovery/history/$runtime_loss_id.json"
jq -e --arg id "$runtime_loss_id" '.request.id==$id and .request.status=="FAILED" and .request.rc==70 and .request.interrupted==true and .request.interrupted_reason=="owner_stale" and ([.actions[] | select(.action=="gstapp_restart" and .request_id==$id and .status=="RUNNING")] | length)==1' "$runtime_loss_history" >/dev/null || fail 'runtime loss fixture did not persist owner-stale gstApp history'
rm -rf "$PIM_CAMERA_RUN_DIR"
write_runtime
expect_rc 0 cam_owner_create "$DAEMON_PID"
cam_owner_set_lifecycle ACTIVE
export_owner_context
runtime_loss_history_before=$(fingerprint "$runtime_loss_history")
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick
jq -e '.type=="gstapp_restart" and .source=="liveness" and .reason=="gstapp process absent"' "$PIM_CAMERA_RUN_DIR/recovery/pending.json" >/dev/null || fail 'liveness did not submit retry after RuntimeDirectory result loss'
runtime_loss_retry_id=$(jq -r .id "$PIM_CAMERA_RUN_DIR/recovery/pending.json")
cam_request_claim
cam_request_transition QUIESCING
cam_request_transition RUNNING
expect_rc 0 cam_action_counter_begin gstapp_restart "$runtime_loss_retry_id"
jq -e --arg id "$runtime_loss_retry_id" '.actions.gstapp_restart.attempted==2 and .actions.gstapp_restart.succeeded==0 and .actions.gstapp_restart.failed==1 and .actions.gstapp_restart.consecutive_failures==1 and .actions.gstapp_restart.last_request_id==$id and .actions.gstapp_restart.last_status=="RUNNING"' "$PIM_CAMERA_STATE_DIR/recovery/state.json" >/dev/null || fail 'liveness retry did not settle missing-result predecessor exactly once'
[ "$runtime_loss_history_before" = "$(fingerprint "$runtime_loss_history")" ] || fail 'liveness retry rewrote missing-result predecessor history'

echo '=== #149: a finished predecessor whose result was lost to a reboot still lets liveness resubmit ==='
# The case above is a predecessor interrupted while RUNNING.  This one finished: its
# history and the state counter persist under the state dir, but its result lived in
# the RuntimeDirectory (/run, tmpfs) and a reboot dropped it.  Requiring the result
# returned 70 on every tick and liveness never resubmitted - on the board kill_test.sh
# left gstApp down for about four minutes until chk_cam_operate.sh's file ladder fired.
finished_predecessor() {   # $1 = SUCCEEDED|FAILED; leaves a finished gstapp_restart in boot-a
    local status=$1 rc=0 id
    [ "$status" = SUCCEEDED ] || rc=1
    reset_case; owner_at ACTIVE
    printf 'vcm\n' > "$WORK/procs"; touch "$PIM_CAMERA_DEVICE_ROOT/video3"
    id=$(cam_request_submit gstapp_restart liveness 'previous boot restart')
    cam_request_claim; cam_request_transition QUIESCING; cam_request_transition RUNNING
    cam_action_counter_begin gstapp_restart "$id"
    cam_action_counter_finish gstapp_restart "$id" "$status" "$rc"
    cam_request_transition VERIFYING
    cam_request_finish "$status" "$rc"
    [ -e "$PIM_CAMERA_RUN_DIR/recovery/results/$id.json" ] || fail "#149 fixture did not publish a $status result"
    FINISHED_ID=$id
}
simulate_reboot() {   # /run is tmpfs: results, owner and leases go; state and history stay
    rm -rf "$PIM_CAMERA_RUN_DIR"; mkdir -p "$PIM_CAMERA_RUN_DIR"; write_runtime
    printf 'boot-b\n' > "$PIM_CAMERA_BOOT_ID_FILE"; fake_stat 333
    owner_at ACTIVE
}
for prior in SUCCEEDED:0 FAILED:1; do
    finished_predecessor "${prior%%:*}"
    [ "$(_cl_gstapp_failures)" = "${prior#*:}" ] || fail "#149 same-boot control did not read ${prior%%:*} failures"
    simulate_reboot
    [ -e "$PIM_CAMERA_STATE_DIR/recovery/history/$FINISHED_ID.json" ] && [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/results/$FINISHED_ID.json" ] \
        || fail '#149 reboot simulation did not keep history and drop the result'
    [ "$(_cl_gstapp_failures)" = "${prior#*:}" ] || fail "#149 ${prior%%:*} predecessor from a previous boot did not carry its failure count"
    : > "$PIM_CAMERA_CALL_LOG"
    expect_rc 0 cam_liveness_tick
    jq -e '.type=="gstapp_restart" and .source=="liveness" and .reason=="gstapp process absent"' "$PIM_CAMERA_RUN_DIR/recovery/pending.json" >/dev/null \
        || fail "#149 liveness did not resubmit after a reboot dropped the ${prior%%:*} predecessor result"
done
echo '=== #193: counter SUCCEEDED + request FAILED rc 70 owner_stale still lets liveness resubmit ==='
# The action finished (counter SUCCEEDED) but the owner died before the request was
# finished; the next owner's reconcile then marked the request interrupted.  The
# interruption keys made _cl_gstapp_failures return 70 on every tick (issue #193).
interrupted_predecessor() {   # $1 = jq filter applied to history .request; leaves boot-b
    local hist
    finished_predecessor SUCCEEDED
    simulate_reboot
    hist="$PIM_CAMERA_STATE_DIR/recovery/history/$FINISHED_ID.json"
    jq -c ".request |= (.status=\"FAILED\" | .rc=70 | .interrupted=true | .interrupted_reason=\"owner_stale\" | $1)" "$hist" > "$WORK/hist.next" \
        && mv "$WORK/hist.next" "$hist"
}
interrupted_predecessor .
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick
jq -e '.type=="gstapp_restart" and .source=="liveness"' "$PIM_CAMERA_RUN_DIR/recovery/pending.json" >/dev/null \
    || fail '#193 liveness did not resubmit after an owner_stale interrupted request'
# Fail-closed controls (an unknown interruption reason, a SUCCEEDED or rc!=70 request
# carrying interruption keys): each must keep failing closed and submit nothing.
for mutate in '.interrupted_reason="bogus"' '.status="SUCCEEDED"' '.rc=71'; do
    interrupted_predecessor "$mutate"
    : > "$PIM_CAMERA_CALL_LOG"
    expect_rc 70 cam_liveness_tick
    [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/pending.json" ] || fail "#193 corrupt interrupted request ($mutate) submitted recovery"
done
echo '=== #193: a reboot without ExecStop (startup sweep reason "interrupted") also lets liveness resubmit ==='
# /run is lost, so the next owner's cam_reconcile_interrupted closes the VERIFYING request
# with interrupted_reason "interrupted" rather than owner_stale.
reset_case; owner_at ACTIVE
printf 'vcm\n' > "$WORK/procs"; touch "$PIM_CAMERA_DEVICE_ROOT/video3"
sweep_id=$(cam_request_submit gstapp_restart liveness 'verifying when power was lost')
cam_request_claim; cam_request_transition QUIESCING; cam_request_transition RUNNING
cam_action_counter_begin gstapp_restart "$sweep_id"
cam_action_counter_finish gstapp_restart "$sweep_id" SUCCEEDED 0
cam_request_transition VERIFYING
simulate_reboot
expect_rc 0 cam_reconcile_interrupted
sweep_hist="$PIM_CAMERA_STATE_DIR/recovery/history/$sweep_id.json"
jq -e '.request | .status=="FAILED" and .rc==70 and .interrupted==true and .interrupted_reason=="interrupted"' "$sweep_hist" >/dev/null \
    || fail '#193 fixture did not produce the startup-sweep interruption shape'
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 0 cam_liveness_tick
jq -e '.type=="gstapp_restart" and .source=="liveness"' "$PIM_CAMERA_RUN_DIR/recovery/pending.json" >/dev/null \
    || fail '#193 liveness did not resubmit after a startup-sweep interrupted request'
# Control: the same shape with a result still present is not the lost-/run case.
rm -f "$PIM_CAMERA_RUN_DIR/recovery/pending.json"
mkdir -p "$PIM_CAMERA_RUN_DIR/recovery/results"
_cr_result_from_terminal "$(jq -c .request "$sweep_hist")" > "$PIM_CAMERA_RUN_DIR/recovery/results/$sweep_id.json"
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 70 cam_liveness_tick
[ ! -e "$PIM_CAMERA_RUN_DIR/recovery/pending.json" ] || fail '#193 startup-sweep shape with a result submitted recovery'
finished_predecessor SUCCEEDED
simulate_reboot
jq '.actions.gstapp_restart.last_status="FAILED" | .actions.gstapp_restart.last_rc=1' "$PIM_CAMERA_STATE_DIR/recovery/state.json" > "$WORK/state.next" && mv "$WORK/state.next" "$PIM_CAMERA_STATE_DIR/recovery/state.json"
expect_rc 70 cam_liveness_tick
[ ! -e "$PIM_CAMERA_RUN_DIR/recovery/pending.json" ] || fail '#193 counter/history mismatch submitted recovery'
# Negative control: same boot, owner still live, result missing.  That is not a reboot
# and must keep failing closed.
finished_predecessor SUCCEEDED
rm -f "$PIM_CAMERA_RUN_DIR/recovery/results/$FINISHED_ID.json"
: > "$PIM_CAMERA_CALL_LOG"
expect_rc 70 cam_liveness_tick
! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail '#149 a missing result under a live owner submitted recovery'

reset_case; owner_at ACTIVE; prepare_gst_missing 0
jq '.actions.gstapp_restart.consecutive_failures=5' "$PIM_CAMERA_STATE_DIR/recovery/state.json" > "$WORK/state.impossible" && mv "$WORK/state.impossible" "$PIM_CAMERA_STATE_DIR/recovery/state.json"
impossible_owner_before=$(fingerprint "$PIM_CAMERA_RUN_DIR/owner.json")
impossible_runtime_before=$(fingerprint "$PIM_CAMERA_RUNTIME_JSON")
impossible_state_before=$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")
expect_rc 70 cam_liveness_tick
[ "$impossible_owner_before" = "$(fingerprint "$PIM_CAMERA_RUN_DIR/owner.json")" ] || fail 'impossible gstApp counter mutated owner'
[ "$impossible_runtime_before" = "$(fingerprint "$PIM_CAMERA_RUNTIME_JSON")" ] || fail 'impossible gstApp counter mutated runtime'
[ "$impossible_state_before" = "$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")" ] || fail 'impossible gstApp counter mutated state'
[ ! -e "$PIM_CAMERA_RUN_DIR/recovery/pending.json" ] && [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/active.json" ] || fail 'impossible gstApp counter created a lease'
! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'impossible gstApp counter called request submission'

reset_case; owner_at ACTIVE; prepare_gst_missing 0
jq '.VHL_CAM.i2c2.ch0.enable=false' "$PIM_CAMERA_RUNTIME_JSON" > "$WORK/runtime.next" && mv "$WORK/runtime.next" "$PIM_CAMERA_RUNTIME_JSON"
cam_liveness_tick; ! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'all-disabled runtime requested gstApp recovery'

reset_case; owner_at ACTIVE; prepare_gst_missing 0; printf '3\n' > "$PIM_CAMERA_BG_FLAG_FILE"
cam_liveness_tick; ! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'disconnect requested gstApp recovery'

# #213: BG 끊김 플래그로 복구를 미룰 때 흔적을 남기되, 같은 값은 반복 시간 안에 다시 찍지 않는다.
reset_case; owner_at ACTIVE; prepare_gst_missing 0; printf '3\n' > "$PIM_CAMERA_BG_FLAG_FILE"
_CL_DISCONNECT_LOG_RAW=""; _CL_DISCONNECT_LOG_TS=0
: > "$WORK/disconnect.log"
logger() { printf '%s\n' "$*" >> "$WORK/disconnect.log"; }
PIM_CAMERA_LIVENESS_NOW=100; cam_liveness_tick
[ "$(grep -c 'BG disconnect flag=3' "$WORK/disconnect.log")" -eq 1 ] || fail 'disconnect skip was not logged once'
PIM_CAMERA_LIVENESS_NOW=130; cam_liveness_tick
[ "$(grep -c 'BG disconnect flag=3' "$WORK/disconnect.log")" -eq 1 ] || fail 'same disconnect flag was logged again inside the repeat interval'
printf '5\n' > "$PIM_CAMERA_BG_FLAG_FILE"
PIM_CAMERA_LIVENESS_NOW=131; cam_liveness_tick
[ "$(grep -c 'BG disconnect flag=5' "$WORK/disconnect.log")" -eq 1 ] || fail 'changed disconnect flag was not logged immediately'
PIM_CAMERA_LIVENESS_NOW=200; cam_liveness_tick
[ "$(grep -c 'BG disconnect flag=5' "$WORK/disconnect.log")" -eq 2 ] || fail 'standing disconnect flag was not logged after the repeat interval'
! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'logged disconnect skip requested gstApp recovery'
# 반복 간격이 숫자가 아니면 기본 60초로 돌아간다 — 셸 산술 오류 없이 간격 안에서는 다시 찍지 않는다.
PIM_CAMERA_LIVENESS_DISCONNECT_LOG_REPEAT_SEC=bogus
PIM_CAMERA_LIVENESS_NOW=230; cam_liveness_tick 2> "$WORK/disconnect.err"
[ ! -s "$WORK/disconnect.err" ] || fail 'non-numeric repeat interval produced shell errors'
[ "$(grep -c 'BG disconnect flag=5' "$WORK/disconnect.log")" -eq 2 ] || fail 'non-numeric repeat interval did not fall back to 60 seconds'
unset PIM_CAMERA_LIVENESS_DISCONNECT_LOG_REPEAT_SEC
# 0 표본은 그 episode 를 끝낸다 — 같은 값이 반복 시간 안에 다시 서도 새 episode 로 다시 찍는다.
reset_case; owner_at ACTIVE; prepare_gst_missing 0; printf '0\n' > "$PIM_CAMERA_BG_FLAG_FILE"
PIM_CAMERA_LIVENESS_NOW=240; cam_liveness_tick
reset_case; owner_at ACTIVE; prepare_gst_missing 0; printf '5\n' > "$PIM_CAMERA_BG_FLAG_FILE"
PIM_CAMERA_LIVENESS_NOW=250; cam_liveness_tick
[ "$(grep -c 'BG disconnect flag=5' "$WORK/disconnect.log")" -eq 3 ] || fail 'a recurring disconnect flag after a clear sample was not logged again'
unset -f logger; PIM_CAMERA_LIVENESS_NOW=100

reset_case; owner_at ACTIVE; printf 'vcm\n' > "$WORK/procs"; set_counter 0
cam_liveness_tick; ! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'missing video node requested gstApp recovery'

reset_case; owner_at ACTIVE; prepare_gst_missing 0; export SUBDEV_RC=1
cam_liveness_tick; ! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'unready subdev requested gstApp recovery'

reset_case; owner_at ACTIVE; prepare_gst_missing 0; touch "$PIM_CAMERA_INIT_FLAG"
cam_liveness_tick; ! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'init flag requested gstApp recovery'

reset_case; owner_at ACTIVE; prepare_gst_missing 0; touch "$PIM_CAMERA_RESTART_FLAG"; export SUBDEV_RC=1
cam_liveness_tick; ! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'active restart flag requested gstApp recovery'
rm -f "$PIM_CAMERA_RESTART_FLAG"
cam_liveness_tick; clear_leases
cam_liveness_tick; clear_leases
cam_liveness_tick
[ "$(count_log request:gstapp_restart)" -eq 2 ] || fail 'restart grace did not permit exactly two subdev bypasses'

reset_case; owner_at ACTIVE; prepare_gst_missing 0; export PIM_CAMERA_V4L2_CTL=missing-v4l2-tool
cam_liveness_tick
[ "$(count_log request:gstapp_restart)" -eq 1 ] || fail 'absent v4l2-ctl did not preserve permissive gate'

reset_case; owner_at ACTIVE; prepare_gst_missing 0; printf 'gstApp-helper\n' >> "$WORK/procs"
cam_liveness_tick
[ "$(count_log request:gstapp_restart)" -eq 1 ] || fail 'substring process match suppressed exact gstApp recovery'
clear_leases; : > "$PIM_CAMERA_CALL_LOG"; printf 'gstApp\n' >> "$WORK/procs"
cam_liveness_tick
! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'exact gstApp match created a duplicate request'

reset_case; owner_at ACTIVE; prepare_gst_missing 4
runtime_before=$(cksum "$PIM_CAMERA_RUNTIME_JSON")
cam_liveness_tick
[ "$(count_log request:gstapp_restart)" -eq 1 ] || fail 'below threshold did not request gstapp_restart'
[ "$runtime_before" = "$(cksum "$PIM_CAMERA_RUNTIME_JSON")" ] || fail 'liveness rebuilt or overwrote the fixed runtime'
clear_leases; : > "$PIM_CAMERA_CALL_LOG"; set_counter 5
cam_liveness_tick
[ "$(count_log request:module_reload)" -eq 1 ] || fail 'threshold 5 did not request module_reload'

clear_leases; : > "$PIM_CAMERA_CALL_LOG"; set_counter 2; PIM_CAMERA_LIVENESS_ESCALATION_THRESHOLD=2
cam_liveness_tick
[ "$(count_log request:module_reload)" -eq 1 ] || fail 'test-overridden escalation threshold was ignored'
PIM_CAMERA_LIVENESS_ESCALATION_THRESHOLD=5

reset_case; owner_at ACTIVE; prepare_gst_missing 5; printf '{invalid}\n' > "$PIM_CAMERA_RUNTIME_JSON"
cam_liveness_tick || :; ! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'invalid runtime escalated'

reset_case; owner_at ACTIVE; prepare_gst_missing 0; mkdir -p "$PIM_CAMERA_RUN_DIR/recovery"; printf '{}\n' > "$PIM_CAMERA_RUN_DIR/recovery/pending.json"
cam_liveness_tick || :; ! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'existing lease created another request'

reset_case; owner_at ACTIVE; prepare_gst_missing 0; export PIM_CAMERA_PGREP_ERROR=gstApp
cam_liveness_tick || :; ! grep -q '^request:' "$PIM_CAMERA_CALL_LOG" || fail 'gstApp inspection error was treated as absence'

echo '=== liveness gstApp failures remain retryable until module escalation ==='
cam_action_gstapp_restart() { return 23; }
reset_case; owner_at ACTIVE; prepare_gst_missing 0
for failure in 1 2 3 4 5; do
    cam_liveness_tick
    jq -e '.type=="gstapp_restart" and .source=="liveness" and .reason=="gstapp process absent"' "$PIM_CAMERA_RUN_DIR/recovery/pending.json" >/dev/null || fail "liveness failure $failure did not submit exact gstApp request"
    cam_request_claim
    if [ "$failure" -eq 1 ]; then
        PIM_CAMERA_TEST_FAILPOINT=retryable_liveness_before_finish expect_rc 70 cam_execute_pending_request
        request_id=$(jq -r .id "$PIM_CAMERA_RUN_DIR/recovery/active.json")
        history_file="$PIM_CAMERA_STATE_DIR/recovery/history/$request_id.json"
        result_file="$PIM_CAMERA_RUN_DIR/recovery/results/$request_id.json"
        jq -e '.status=="RUNNING" and (has("rc")|not) and (has("finished_at")|not)' "$PIM_CAMERA_RUN_DIR/recovery/active.json" >/dev/null || fail 'retry failpoint wrote a nonterminal FAILED request'
        jq -e '.request.status=="RUNNING" and (.actions[-1].status=="FAILED") and (.actions[-1].rc==23)' "$history_file" >/dev/null || fail 'retry failpoint did not preserve the recoverable RUNNING/terminal-action pair'
        [ ! -e "$result_file" ] || fail 'retry failpoint published a premature request result'

        cp "$history_file" "$WORK/retry-history.valid"
        jq '.actions[-1].rc=24' "$history_file" > "$WORK/retry-history.invalid" && mv "$WORK/retry-history.invalid" "$history_file"
        retry_active_before=$(fingerprint "$PIM_CAMERA_RUN_DIR/recovery/active.json")
        retry_owner_before=$(fingerprint "$PIM_CAMERA_RUN_DIR/owner.json")
        retry_state_before=$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")
        retry_history_before=$(fingerprint "$history_file")
        retry_result_before=$(fingerprint "$result_file")
        expect_rc 70 _coc_fail_retryable_liveness_gstapp 23
        [ "$retry_active_before" = "$(fingerprint "$PIM_CAMERA_RUN_DIR/recovery/active.json")" ] || fail 'invalid retry evidence mutated active request'
        [ "$retry_owner_before" = "$(fingerprint "$PIM_CAMERA_RUN_DIR/owner.json")" ] || fail 'invalid retry evidence mutated owner'
        [ "$retry_state_before" = "$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")" ] || fail 'invalid retry evidence mutated counters'
        [ "$retry_history_before" = "$(fingerprint "$history_file")" ] || fail 'invalid retry evidence mutated history'
        [ "$retry_result_before" = "$(fingerprint "$result_file")" ] || fail 'invalid retry evidence published a result'
        cp "$WORK/retry-history.valid" "$history_file"

        printf '{malformed result}\n' > "$result_file"
        retry_active_before=$(fingerprint "$PIM_CAMERA_RUN_DIR/recovery/active.json")
        retry_owner_before=$(fingerprint "$PIM_CAMERA_RUN_DIR/owner.json")
        retry_state_before=$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")
        retry_history_before=$(fingerprint "$history_file")
        retry_result_before=$(fingerprint "$result_file")
        expect_rc 70 _coc_fail_retryable_liveness_gstapp 23
        [ "$retry_active_before" = "$(fingerprint "$PIM_CAMERA_RUN_DIR/recovery/active.json")" ] || fail 'malformed result mutated active request'
        [ "$retry_owner_before" = "$(fingerprint "$PIM_CAMERA_RUN_DIR/owner.json")" ] || fail 'malformed result mutated owner'
        [ "$retry_state_before" = "$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")" ] || fail 'malformed result mutated counters'
        [ "$retry_history_before" = "$(fingerprint "$history_file")" ] || fail 'malformed result mutated history'
        [ "$retry_result_before" = "$(fingerprint "$result_file")" ] || fail 'malformed result was overwritten'

        retry_terminal=$(jq -c '.status="FAILED" | .rc=23 | .finished_at=100' "$PIM_CAMERA_RUN_DIR/recovery/active.json")
        retry_result=$(jq -c '{id,type,status,rc,source,reason,created_at,finished_at}' <<<"$retry_terminal")
        printf '%s\n' "$retry_result" > "$result_file"
        retry_result_before=$(fingerprint "$result_file")
        expect_rc 23 _coc_fail_retryable_liveness_gstapp 23
        [ "$retry_result_before" = "$(fingerprint "$result_file")" ] || fail 'exact result-first retry rewrote result evidence'
        jq -e '.request.status=="FAILED" and .request.rc==23 and .request.finished_at==100' "$history_file" >/dev/null || fail 'exact result-first retry did not complete history from result'
    elif [ "$failure" -eq 2 ]; then
        PIM_CAMERA_TEST_FAILPOINT=retryable_liveness_after_finish expect_rc 70 cam_execute_pending_request
        request_id=$(jq -r '.actions.gstapp_restart.last_request_id' "$PIM_CAMERA_STATE_DIR/recovery/state.json")
        history_file="$PIM_CAMERA_STATE_DIR/recovery/history/$request_id.json"
        result_file="$PIM_CAMERA_RUN_DIR/recovery/results/$request_id.json"
        [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/active.json" ] || fail 'post-finish failpoint retained active lease'
        [ "$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")" = RECOVERING ] || fail 'post-finish failpoint did not preserve RECOVERING owner'
        repair_state_before=$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")
        repair_history_before=$(fingerprint "$history_file")
        repair_result_before=$(fingerprint "$result_file")
        printf 'vcm\ngstApp\n' > "$WORK/procs"
        monitor_effects_before=$(monitor_effect_count)
        monitor_liveness_before=$(grep -c '^systemctl:is-active ord-operate.service$' "$PIM_CAMERA_CALL_LOG" || true)
        expect_rc 0 cam_monitor_control_iteration monitor_config_reload
        [ "$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")" = ACTIVE ] || fail 'same-process next loop did not repair owner ACTIVE'
        [ "$repair_state_before" = "$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")" ] || fail 'same-process repair duplicated counter write'
        [ "$repair_history_before" = "$(fingerprint "$history_file")" ] || fail 'same-process repair duplicated history write'
        [ "$repair_result_before" = "$(fingerprint "$result_file")" ] || fail 'same-process repair duplicated result write'
        [ "$monitor_effects_before" = "$(monitor_effect_count)" ] || fail 'same-process monitor repair created an action or reloaded config'
        [ "$(grep -c '^systemctl:is-active ord-operate.service$' "$PIM_CAMERA_CALL_LOG" || true)" -gt "$monitor_liveness_before" ] || fail 'same-process monitor repair did not make ACTIVE liveness eligible'
        [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/pending.json" ] && [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/active.json" ] || fail 'same-process monitor repair created a lease'

        cam_owner_set_lifecycle RECOVERING
        unset PIM_CAMERA_OWNER_BOOT_ID PIM_CAMERA_OWNER_INVOCATION PIM_CAMERA_OWNER_PID
        unset PIM_CAMERA_OWNER_PROC_START_TIME PIM_CAMERA_OWNER_TOKEN PIM_CAMERA_OWNER_CREATED_AT
        _coc_export_owner_context
        monitor_effects_before=$(monitor_effect_count)
        monitor_liveness_before=$(grep -c '^systemctl:is-active ord-operate.service$' "$PIM_CAMERA_CALL_LOG" || true)
        set +e
        PIM_CAMERA_TEST_MONITOR_ONCE=1 \
        PIM_CAMERA_TEST_MONITOR_RELOAD_TRACE="$PIM_CAMERA_CALL_LOG" \
            /usr/bin/timeout 10 bash "$PIM_BIN/chk_cam_operate.sh"
        daemon_loop_rc=$?
        set -e
        daemon_loop_lifecycle=$(jq -r '.lifecycle // empty' "$PIM_CAMERA_RUN_DIR/owner.json")
        if [ "$daemon_loop_rc" -ne 0 ] || [ "$daemon_loop_lifecycle" != ACTIVE ]; then
            printf 'ROUND3_RED: daemon_callsite_rc=%s lifecycle=%s\n' "$daemon_loop_rc" "$daemon_loop_lifecycle" >&2
            fail 'actual daemon monitor callsite did not repair the no-pending partial'
        fi
        [ "$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")" = ACTIVE ] || fail 'restarted-loop repair did not restore owner ACTIVE'
        [ "$repair_state_before" = "$(fingerprint "$PIM_CAMERA_STATE_DIR/recovery/state.json")" ] || fail 'restarted-loop repair duplicated counter write'
        [ "$repair_history_before" = "$(fingerprint "$history_file")" ] || fail 'restarted-loop repair duplicated history write'
        [ "$repair_result_before" = "$(fingerprint "$result_file")" ] || fail 'restarted-loop repair duplicated result write'
        [ "$monitor_effects_before" = "$(monitor_effect_count)" ] || fail 'restarted-loop monitor repair created an action or reloaded config'
        [ "$(grep -c '^systemctl:is-active ord-operate.service$' "$PIM_CAMERA_CALL_LOG" || true)" -gt "$monitor_liveness_before" ] || fail 'restarted-loop monitor repair did not make ACTIVE liveness eligible'
        [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/pending.json" ] && [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/active.json" ] || fail 'restarted-loop monitor repair created a lease'
        monitor_effects_before=$(monitor_effect_count)
        expect_rc 1 cam_monitor_control_iteration monitor_config_reload
        [ -z "${PIM_CAMERA_MONITOR_WORK_TYPE:-}" ] || fail 'post-repair no-work iteration retained stale work type'
        [ "$monitor_effects_before" = "$(monitor_effect_count)" ] || fail 'post-repair no-work iteration reused repair work'
        printf 'vcm\n' > "$WORK/procs"
    else
        expect_rc 23 cam_execute_pending_request
    fi
    jq -e --argjson failure "$failure" '.actions.gstapp_restart.failed==$failure and .actions.gstapp_restart.consecutive_failures==$failure and .actions.gstapp_restart.last_status=="FAILED" and .actions.gstapp_restart.last_rc==23' "$PIM_CAMERA_STATE_DIR/recovery/state.json" >/dev/null || fail "liveness failure $failure was not countered exactly"
    [ "$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")" = ACTIVE ] || fail "liveness failure $failure made the owner terminal"
    [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/pending.json" ] && [ ! -e "$PIM_CAMERA_RUN_DIR/recovery/active.json" ] || fail "liveness failure $failure retained a lease"
done
cam_liveness_tick
jq -e '.type=="module_reload" and .source=="liveness" and .reason=="gstapp process absent"' "$PIM_CAMERA_RUN_DIR/recovery/pending.json" >/dev/null || fail 'five actual gstApp failures did not escalate the next tick to module_reload'

reset_case; owner_at ACTIVE; prepare_gst_missing 0
cam_request_submit gstapp_restart legacy-restart-app legacy-wrapper >/dev/null
cam_request_claim
expect_rc 23 cam_execute_pending_request
[ "$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")" = DEGRADED ] || fail 'legacy gstApp failure did not remain terminal DEGRADED'

cam_action_module_reload() { return 24; }
cam_action_camera_hard_reset() { return 24; }
cam_action_reboot_fallback() { return 24; }
reset_case; owner_at ACTIVE; prepare_gst_missing 5
cam_liveness_tick
jq -e '.type=="module_reload" and .source=="liveness"' "$PIM_CAMERA_RUN_DIR/recovery/pending.json" >/dev/null || fail 'non-gst liveness case did not submit module_reload'
cam_request_claim
expect_rc 24 cam_execute_pending_request
[ "$(jq -r .lifecycle "$PIM_CAMERA_RUN_DIR/owner.json")" = DEGRADED ] || fail 'non-gst liveness failure did not remain terminal DEGRADED'

echo '=== one-pass compatibility shim is finite ==='
cat > "$WORK/stub/recoveryctl" <<'SH'
#!/bin/sh
printf 'shim:%s\n' "$*" >> "$PIM_CAMERA_CALL_LOG"
exit 0
SH
chmod +x "$WORK/stub/recoveryctl"
PIM_CAMERA_RECOVERYCTL="$WORK/stub/recoveryctl" timeout 2 bash "$PIM_BIN/restart_app.sh"
[ "$(count_log 'shim:request gstapp_restart --source legacy-restart-app --reason legacy-wrapper --wait 120')" -eq 1 ] || fail 'restart_app shim did not forward exactly once'

echo '=== the owner context verdict ==='
# _cl_owner_matches_context guards each step of the ordered stop.  It used to spawn a
# schema jq and one jq per field; it is now _cr_owner_matches_exported_context (its jq
# count is pinned by test/cam_link/jq_budget_test.sh).  The table pins the verdict: the
# owner passes the schema and its six fields equal the context's (the schema already keeps
# them non-empty).  A damaged owner is refused - several documents, also against the
# two-line context an adopt of such an owner made, or a string field ending in a newline
# (the old per-field command substitution trimmed that newline).
ctx_owner='{"boot_id":"boot-a","invocation_id":"inv-1","pid":4242,"proc_start_time":"111","token":"tok-1","created_at":1700000000,"lifecycle":"ACTIVE"}'
ctx_case() {
    local want=$1 what=$2 owner=$3 got=0
    shift 3
    (
        local kv
        export PIM_CAMERA_OWNER_BOOT_ID=boot-a PIM_CAMERA_OWNER_INVOCATION=inv-1 PIM_CAMERA_OWNER_PID=4242 \
            PIM_CAMERA_OWNER_PROC_START_TIME=111 PIM_CAMERA_OWNER_TOKEN=tok-1 PIM_CAMERA_OWNER_CREATED_AT=1700000000
        for kv in "$@"; do export "${kv?}"; done
        _CR_JQ_MEMO=(); _CR_JQ_MEMO_BYTES=0
        _cl_owner_matches_context "$owner"
    ) || got=$?
    [ "$got" -eq "$want" ] || fail "owner context: $what returned $got, not $want"
}
ctx_case 0 'the owner' "$ctx_owner"
ctx_case 0 'the owner while stopping' "${ctx_owner/ACTIVE/STOPPING}"
ctx_case 69 'another boot' "${ctx_owner/boot-a/boot-b}"
ctx_case 69 'another invocation' "${ctx_owner/inv-1/inv-2}"
ctx_case 69 'another pid' "${ctx_owner/4242,/4243,}"
ctx_case 69 'another start time' "${ctx_owner/\"111\"/\"112\"}"
ctx_case 69 'another token' "${ctx_owner/tok-1/tok-2}"
ctx_case 69 'another created_at' "${ctx_owner/1700000000/1700000001}"
ctx_case 69 'an empty token in the context' "$ctx_owner" PIM_CAMERA_OWNER_TOKEN=
ctx_case 69 'no created_at' "${ctx_owner/,\"created_at\":1700000000/}"
ctx_case 69 'a pid written as a string' "${ctx_owner/\"pid\":4242,/\"pid\":\"4242\",}"
ctx_case 69 'a lifecycle outside the schema' "${ctx_owner/ACTIVE/BOGUS}"
ctx_case 69 'two documents' "$ctx_owner"$'\n'"$ctx_owner"
ctx_case 69 'two documents against a two-line context' "$ctx_owner"$'\n'"$ctx_owner" \
    PIM_CAMERA_OWNER_BOOT_ID=$'boot-a\nboot-a' PIM_CAMERA_OWNER_INVOCATION=$'inv-1\ninv-1' \
    PIM_CAMERA_OWNER_PID=$'4242\n4242' PIM_CAMERA_OWNER_PROC_START_TIME=$'111\n111' \
    PIM_CAMERA_OWNER_TOKEN=$'tok-1\ntok-1' PIM_CAMERA_OWNER_CREATED_AT=$'1700000000\n1700000000'
ctx_case 69 'a token ending in a newline' "${ctx_owner/\"tok-1\"/\"tok-1\\n\"}"
ctx_case 69 'a boot id ending in a newline' "${ctx_owner/\"boot-a\"/\"boot-a\\n\"}"
ctx_case 69 'not JSON' 'not json'
ctx_case 69 'an empty owner' ''
# The daemon's ordered stop refuses an owner that is not its own before it writes anything.
reset_case
owner_at ACTIVE
before=$(fingerprint "$PIM_CAMERA_RUN_DIR/owner.json")
( PIM_CAMERA_OWNER_TOKEN=tok-other; expect_rc 69 cam_liveness_ordered_stop )
[ "$(fingerprint "$PIM_CAMERA_RUN_DIR/owner.json")" = "$before" ] || fail 'owner context: a foreign stop changed the owner'

echo '=== the owner process state verdict ==='
# _cl_current_boot_owner_process_state tells the systemd hand-off whether the owner's
# process is live, absent or reused.  It used to read the schema, boot_id, pid and
# proc_start_time with four jq.  It now runs the owner context check (one memoised jq,
# the one each caller has just run on the same owner) and then uses the context's values:
# the boot id file against the context's boot id, and /proc (outside the memo) for its pid
# and start time.  The table pins the verdict: an owner that matches the context and is of
# this boot gets the /proc answer; anything else is 69.  The owner's string fields must
# equal the context byte for byte, so a boot id or start time ending in a newline is
# refused (the old per-field command substitution trimmed that newline and passed it).
ps_owner=$ctx_owner
# Exports ctx_case's context, then the overrides given (callers run it in a subshell).
ps_context() {
    local kv
    for kv in PIM_CAMERA_OWNER_BOOT_ID=boot-a PIM_CAMERA_OWNER_INVOCATION=inv-1 PIM_CAMERA_OWNER_PID=4242 \
        PIM_CAMERA_OWNER_PROC_START_TIME=111 PIM_CAMERA_OWNER_TOKEN=tok-1 PIM_CAMERA_OWNER_CREATED_AT=1700000000 "$@"; do
        export "${kv?}"
    done
    _CR_JQ_MEMO=(); _CR_JQ_MEMO_BYTES=0
}
ps_case() {
    local want=$1 what=$2 owner=$3 start=$4 got
    shift 4
    if [ "$start" = none ]; then rm -f "$PIM_CAMERA_PROC_ROOT/$DAEMON_PID/stat"; else fake_stat "$start"; fi
    got=$(ps_context "$@"; _cl_current_boot_owner_process_state "$owner") || got="rc $?"
    [ "$got" = "$want" ] || fail "owner process state: $what gave '$got', not '$want'"
}
reset_case
ps_case live 'the owner' "$ps_owner" 111
ps_case live 'the owner while stopping' "${ps_owner/ACTIVE/STOPPING}" 111
ps_case absent 'the owner without a process' "$ps_owner" none
ps_case reused 'the owner whose pid now has another start time' "$ps_owner" 112
ps_case 'rc 69' 'an owner of another boot' "${ps_owner/boot-a/boot-b}" 111 PIM_CAMERA_OWNER_BOOT_ID=boot-b
ps_case 'rc 69' 'an owner that is not the context' "${ps_owner/tok-1/tok-2}" 111
ps_case 'rc 69' 'a boot id ending in a newline' "${ps_owner/\"boot-a\"/\"boot-a\\n\"}" 111
ps_case 'rc 69' 'a start time ending in a newline' "${ps_owner/\"111\"/\"111\\n\"}" 111
ps_case 'rc 69' 'a pid written as a string' "${ps_owner/\"pid\":4242,/\"pid\":\"4242\",}" 111
ps_case 'rc 69' 'a lifecycle outside the schema' "${ps_owner/ACTIVE/BOGUS}" 111
ps_case 'rc 69' 'two documents' "$ps_owner"$'\n'"$ps_owner" 111
ps_case 'rc 69' 'the owner then null' "$ps_owner"$'\n'null 111
ps_case 'rc 69' 'null then the owner' null$'\n'"$ps_owner" 111
ps_case 'rc 69' 'not JSON' 'not json' 111
ps_case 'rc 69' 'an empty owner' '' 111
# The memo holds the owner check's answer, not the /proc answer: the same owner asked
# again after the process went away is absent, and the second ask ran no jq.
fake_stat 111
(
    ps_context
    _cl_current_boot_owner_process_state "$ps_owner" > "$WORK/ps-first" || exit 91
    [ "${#_CR_JQ_MEMO[@]}" -eq 1 ] || exit 92
    rm -f "$PIM_CAMERA_PROC_ROOT/$DAEMON_PID/stat"
    # shellcheck disable=SC2317 # called by _cr_jq_memo on a miss
    jq() { exit 93; }
    _cl_current_boot_owner_process_state "$ps_owner" > "$WORK/ps-second" || exit 94
) || fail "owner process state: the memo case stopped with $?"
[ "$(cat "$WORK/ps-first")/$(cat "$WORK/ps-second")" = live/absent ] \
    || fail "owner process state: the second ask gave '$(cat "$WORK/ps-second")' after '$(cat "$WORK/ps-first")', not absent after live"
# The hand-off asks inside $(...) right after its own owner check on the same owner, so a
# poll of a live daemon reads the parent's memo and runs no jq.
fake_stat 111
(
    ps_context
    _cl_owner_matches_context "$ps_owner" || exit 91
    # shellcheck disable=SC2317 # called by _cr_jq_memo on a miss
    jq() { exit 93; }
    got=$(_cl_current_boot_owner_process_state "$ps_owner") || exit 92
    [ "$got" = live ] || exit 94
) || fail "owner process state: the poll after the owner check stopped with $?"
# The boot id file is read on every ask: the same owner asked again after the boot id
# changed is 69, not an earlier answer.
(
    ps_context
    _cl_current_boot_owner_process_state "$ps_owner" >/dev/null || exit 91
    printf 'boot-b\n' > "$PIM_CAMERA_BOOT_ID_FILE"
    rc=0; _cl_current_boot_owner_process_state "$ps_owner" >/dev/null || rc=$?
    printf 'boot-a\n' > "$PIM_CAMERA_BOOT_ID_FILE"
    [ "$rc" -eq 69 ] || exit 92
) || fail "owner process state: the boot change case stopped with $?"

echo '=== the stop trap runs with the default IFS ==='
# A trap that cuts short a builtin such as read (or the body of a function called as
# VAR=x f) runs inside that command's temporary environment.  The daemon's
# GetConfig reads its config with IFS=$'\t' read; a TERM there used to run the ordered stop
# with a tab IFS, so _cr_proc_start could not split /proc stat and the daemon took its own
# live owner for dead (69, the board's stop right after startup).  Here a process with the
# daemon's traps waits in such a read and gets TERM; its stop must see the default IFS and
# read a start time from /proc.
rm -f "$WORK/trap-ifs" "$WORK/trap-ifs.ready" "$WORK/trap-ifs.fifo"
# shellcheck disable=SC2016 # expanded by the waiting shell
bash -c '
    out=$1
    source "$PIM_LIB/cam_recovery.sh"; source "$PIM_LIB/cam_recovery_actions.sh"
    source "$PIM_LIB/cam_operate_control.sh"; source "$PIM_LIB/cam_liveness.sh"
    PIM_CAMERA_PROC_ROOT=/proc
    cam_liveness_ordered_stop() { { printf "%q\n" "$IFS"; _cr_proc_start "$$"; } > "$out"; }
    cam_liveness_install_traps
    # A FIFO held open for reading and writing blocks the read until the TERM (no
    # external command: the PATH of this test stubs sleep).
    mkfifo "$out.fifo"; exec 3<>"$out.fifo"
    : > "$out.ready"
    IFS=$'"'"'\t'"'"' read -r _ _ <&3
' trap-ifs "$WORK/trap-ifs" &
trap_ifs_child=$!
# The PATH of this test stubs sleep (it sleeps 0.01s), so the waits here use /bin/sleep.
for _ in $(seq 1 100); do [ -e "$WORK/trap-ifs.ready" ] && break; /bin/sleep 0.05; done
if [ ! -e "$WORK/trap-ifs.ready" ]; then
    kill -KILL "$trap_ifs_child" 2>/dev/null || :
    fail 'trap IFS: the waiting process did not start'
fi
/bin/sleep 0.3
kill -TERM "$trap_ifs_child"
# The trap exits; a trap that did not would leave the process waiting - bound the wait.
for _ in $(seq 1 100); do kill -0 "$trap_ifs_child" 2>/dev/null || break; /bin/sleep 0.05; done
if kill -0 "$trap_ifs_child" 2>/dev/null; then
    kill -KILL "$trap_ifs_child" 2>/dev/null || :
    fail 'trap IFS: the process did not end within 5s of the TERM'
fi
trap_ifs_rc=0; wait "$trap_ifs_child" || trap_ifs_rc=$?
[ "$trap_ifs_rc" -eq 143 ] || fail "trap IFS: the TERM did not end the process through its trap (rc $trap_ifs_rc)"
[ -s "$WORK/trap-ifs" ] || fail 'trap IFS: the trap did not run the stop'
seen_ifs='' seen_start=''
{ IFS= read -r seen_ifs; IFS= read -r seen_start; } < "$WORK/trap-ifs" || :
[ "$seen_ifs" = "$(printf '%q' $' \t\n')" ] || fail "trap IFS: the stop ran with IFS $seen_ifs"
[[ $seen_start =~ ^[0-9]+$ ]] || fail "trap IFS: the stop could not read a start time from /proc ('$seen_start')"

echo 'cam liveness: PASS'
