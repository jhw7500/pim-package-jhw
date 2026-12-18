#!/usr/bin/env bash
# 이슈 #276: 하드 리셋이 실패하면 재부팅 단계로 넘어가는지, 넘어가지 못하면 사유가 로그에 남는지,
# 중간에 실패한 뒤의 하드 리셋이 unbind 를 지나는지 본다.
#
# - 보드 .6(2026-12-04)에서는 재부팅이 reboot_fallback 의 counter_finish 를 history 쓰기와 state 쓰기
#   사이에서 잘랐다. 그 뒤 reboot_fallback 의 시작 검사가 로그 없이 70 으로 끝났다. 그 모양을 실제
#   코드로 만든다: 실패 지점 counter_finish_after_history → /run 삭제와 boot id 변경 → 부팅 정리
#   (cam_reconcile_interrupted).
# - unbind 실패는 unbind 파일을 /dev/full 로 향한 심볼릭 링크로 만든다(cam_sysfs_write 는 -w 검사 뒤
#   printf > 파일이라 ENOSPC 로 rc=1). 장치가 드라이버에 붙어 있는지는 드라이버 폴더의 장치 항목으로
#   나타낸다(커널 sysfs 와 같다).
# 실제 복구 라이브러리와 가짜 sysfs·명령 스텁만 쓴다. 어떤 것도 재부팅하지 않는다.
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pim-hard-reset-escalation.XXXXXX")
export WORK
trap 'rm -rf "$WORK"' EXIT
export PIM_LIB="$ROOT/dist/pim/opt/pim/lib"
export PIM_BIN="$ROOT/dist/pim/opt/pim/bin"
export PIM_CAMERA_RUN_DIR="$WORK/run"
export PIM_CAMERA_STATE_DIR="$WORK/state"
export PIM_CAMERA_BOOT_ID_FILE="$WORK/boot-id"
export PIM_CAMERA_PROC_ROOT="$WORK/proc"
export PIM_CAMERA_RUNTIME_JSON="$WORK/run/config/pim_runtime.json"
export PIM_CAMERA_SOURCE_ROOT="$WORK/source"
export PIM_CAMERA_RUNTIME_HELPER="$PIM_BIN/camera_runtime_config.py"
export PIM_CAMERA_CONTROL_WORK_DIR="$PIM_CAMERA_RUN_DIR/control"
export PIM_CAMERA_SYSFS_ROOT="$WORK/sys"
export PIM_CAMERA_DEVICE_ROOT="$WORK/dev"
export PIM_CAMERA_CALL_LOG="$WORK/calls"
export PIM_CAMERA_ACTION_LOG="$WORK/actions.log"
export PIM_CAMERA_START_CAM="$WORK/start-cam"
export PIM_CAMERA_SHM_DIR="$WORK/shm"
export PIM_CAMERA_PROCESS_ROOT="$WORK/processes"
export PIM_CAMERA_SYSTEMCTL=systemctl
export PIM_CAMERA_SESSION_TIME_FILE="$WORK/start-time"
EDGE_TEMPLATE="$ROOT/dist/pim/opt/pim/config/edgeconf_pim_base.json"
ORD_TEMPLATE="$ROOT/dist/pim/opt/pim/config/ord_vcm_conf.json"
DRV="$PIM_CAMERA_SYSFS_ROOT/bus/platform/drivers"
DAEMON_PID=4242
: > "$PIM_CAMERA_ACTION_LOG"

fail() {
    echo "FAIL: $*" >&2
    if [ -s "$PIM_CAMERA_ACTION_LOG" ]; then sed 's/^/  action: /' "$PIM_CAMERA_ACTION_LOG" >&2; fi
    exit 1
}
ok() { echo "ok: $*"; }
fake_stat() { mkdir -p "$PIM_CAMERA_PROC_ROOT/$DAEMON_PID"; { printf '%s' "$DAEMON_PID (cam-operate) S"; for _ in $(seq 1 18); do printf ' 0'; done; printf ' 111 0 0\n'; } > "$PIM_CAMERA_PROC_ROOT/$DAEMON_PID/stat"; }
runtime() {
    mkdir -p "$(dirname "$PIM_CAMERA_RUNTIME_JSON")" "$WORK/recordings"
    jq -s --arg tmp "$WORK/recordings" '
        .[1] + { VHL_CAM:.[0].VHL_CAM,
                 NETWORK:{ETH1:(.[0].NETWORK.ETH1 | {ping_check_enable, client_ip_addr, ping_max_fail_count})} } |
        .VHL_CAM.tmp_path=$tmp | .VHL_CAM.capture.enable=false
    ' "$EDGE_TEMPLATE" "$ORD_TEMPLATE" > "$PIM_CAMERA_RUNTIME_JSON"
    printf '%s\n' '20260901 12:34:56' > "$PIM_CAMERA_SESSION_TIME_FILE"
}
# $1=1 이면 두 캡처 장치가 isi-capture 에 붙어 있다. $2=1 이면 isi-capture/unbind 쓰기가 실패한다.
prepare_sysfs() {
    local bound=$1 cap_fail=$2 d
    rm -rf "$DRV" "$PIM_CAMERA_SYSFS_ROOT/bus/platform/devices"
    for d in mxc-mipi-csi2-sam mxc-isi isi-capture isi-m2m; do mkdir -p "$DRV/$d"; : > "$DRV/$d/unbind"; : > "$DRV/$d/bind"; done
    if [ "$cap_fail" = 1 ]; then rm -f "$DRV/isi-capture/unbind"; ln -s /dev/full "$DRV/isi-capture/unbind"; fi
    if [ "$bound" = 1 ]; then touch "$DRV/isi-capture/32e00000.isi:cap_device" "$DRV/isi-capture/32e02000.isi:cap_device"; fi
    mkdir -p "$PIM_CAMERA_DEVICE_ROOT" "$PIM_CAMERA_SHM_DIR"; : > "$PIM_CAMERA_DEVICE_ROOT/video3"; : > "$PIM_CAMERA_DEVICE_ROOT/video4"
}
prepare_stubs() {
    local cmd
    mkdir -p "$WORK/stub"; : > "$PIM_CAMERA_CALL_LOG"
    for cmd in rmmod modprobe reboot logger sleep; do
        printf '#!/bin/sh\nprintf "%%s %%s\\n" "$(basename "$0")" "$*" >> "$PIM_CAMERA_CALL_LOG"\nexit 0\n' > "$WORK/stub/$cmd"
        chmod +x "$WORK/stub/$cmd"
    done
    printf '#!/bin/sh\nprintf "lsmod\\n" >> "$PIM_CAMERA_CALL_LOG"\nexit 0\n' > "$WORK/stub/lsmod"
    printf '#!/bin/sh\nprintf "systemctl %%s\\n" "$*" >> "$PIM_CAMERA_CALL_LOG"\nexit 0\n' > "$WORK/stub/systemctl"
    printf '#!/bin/sh\nprintf "start_cam\\n" >> "$PIM_CAMERA_CALL_LOG"\nexit 0\n' > "$PIM_CAMERA_START_CAM"
    printf '#!/bin/sh\nexit 1\n' > "$WORK/stub/pgrep"; cp "$WORK/stub/pgrep" "$WORK/stub/pkill"
    chmod +x "$WORK/stub/lsmod" "$WORK/stub/systemctl" "$PIM_CAMERA_START_CAM" "$WORK/stub/pgrep" "$WORK/stub/pkill"
    export PATH="$WORK/stub:$PATH"
}

fake_stat
prepare_stubs
# shellcheck source=/dev/null
source "$PIM_LIB/cam_recovery.sh"
# shellcheck source=/dev/null
source "$PIM_LIB/cam_recovery_actions.sh"
# shellcheck source=/dev/null
source "$PIM_LIB/cam_operate_control.sh"
# shellcheck source=/dev/null
source "$PIM_LIB/cam_liveness.sh"
_cr_fsync_file() { :; }
_cr_fsync_dir() { :; }

boot_n=0
new_boot() { boot_n=$((boot_n + 1)); printf 'boot-%s\n' "$boot_n" > "$PIM_CAMERA_BOOT_ID_FILE"; }
start_daemon() { runtime; rm -f "$PIM_CAMERA_RUN_DIR/owner.json"; cam_owner_create "$DAEMON_PID" || fail "owner create rc=$?"; cam_owner_set_lifecycle ACTIVE || fail "lifecycle rc=$?"; }
fresh() { rm -rf "$PIM_CAMERA_RUN_DIR" "$PIM_CAMERA_STATE_DIR"; new_boot; start_daemon; }
# 재부팅: RuntimeDirectory(/run)가 지워지고 boot id 가 바뀐 뒤 데몬 기동이 부팅 정리를 돈다.
reboot_sim() { rm -rf "$PIM_CAMERA_RUN_DIR"; new_boot; start_daemon; cam_reconcile_interrupted || fail "startup sweep rc=$?"; }

# 요청 하나를 counter_finish 의 두 쓰기 사이에서 끊는다(소유자는 살아 있다). $1 끊을 행동, $2 요청 종류,
# $3·$4 그 행동의 끝 상태와 rc, $5(선택) 같은 요청에서 먼저 실패로 끝난 행동(이슈 경로: 하드 리셋 실패 뒤 재부팅).
cut_finish() {
    local action=$1 type=$2 status=$3 rc=$4 first=${5:-} id frc=0
    id=$(cam_request_submit "$type" operator "torn finish probe") || fail "submit $type rc=$?"
    cam_request_claim || fail "claim rc=$?"
    cam_request_transition QUIESCING || fail "QUIESCING rc=$?"
    cam_request_transition RUNNING || fail "RUNNING rc=$?"
    if [ -n "$first" ]; then
        cam_action_counter_begin "$first" "$id" || fail "begin $first rc=$?"
        cam_action_counter_finish "$first" "$id" FAILED 1 || fail "finish $first rc=$?"
    fi
    cam_action_counter_begin "$action" "$id" || fail "begin $action rc=$?"
    PIM_CAMERA_TEST_FAILPOINT=counter_finish_after_history cam_action_counter_finish "$action" "$id" "$status" "$rc" || frc=$?
    [ "$frc" -eq 70 ] || fail "the failpoint did not stop the finish (rc=$frc)"
    TORN_ID=$id
}
# cut_finish 뒤 재부팅한다. 인자는 cut_finish 와 같다.
make_torn() {
    local action=$1 status=$3 id
    cut_finish "$@"
    id=$TORN_ID
    reboot_sim
    # 이 시험 틀이 .6 에서 잰 모양을 만드는지 먼저 본다.
    jq -e --arg a "$action" --arg id "$id" '.actions[$a] | .last_request_id==$id and .last_status=="RUNNING" and .last_finished_at==null' \
        "$(_cr_state_file)" >/dev/null || fail "torn fixture: the $action state slot is not RUNNING"
    jq -e --arg a "$action" --arg id "$id" --arg s "$status" '
        ([.actions[] | select(.action==$a and .request_id==$id) | .status] == [$s]) and
        .request.status=="FAILED" and .request.rc==70 and .request.interrupted==true and .request.interrupted_reason=="interrupted"
    ' "$(_cr_history_file "$id")" >/dev/null || fail "torn fixture: the history is not the board .6 shape"
    [ ! -e "$(_cr_result_file "$id")" ] || fail "torn fixture: the result survived the reboot"
}
run_hard_reset() {
    : > "$PIM_CAMERA_CALL_LOG"; : > "$PIM_CAMERA_ACTION_LOG"
    export PIM_CAMERA_AUTO_REBOOT=1
    CELL_ID=$(cam_request_submit camera_hard_reset "$1" "unbind fail probe") || fail "submit rc=$?"
    CELL_RC=0; cam_poll_pending_request || CELL_RC=$?
}
reached_reboot() { grep -Fq "action begin: reboot_fallback" "$PIM_CAMERA_ACTION_LOG" && grep -q '^reboot ' "$PIM_CAMERA_CALL_LOG"; }
counters() { jq -c '.actions.reboot_fallback | [.attempted, .succeeded, .failed, .consecutive_failures, .last_status]' "$(_cr_state_file)"; }

echo '=== 1-2: clean counters, hard reset unbind failure escalates to reboot_fallback ==='
for src in operator monitor; do
    fresh; prepare_sysfs 1 1; run_hard_reset "$src"
    grep -Fq "step failed: action=camera_hard_reset step=unbind_cap:32e00000.isi:cap_device rc=1" "$PIM_CAMERA_ACTION_LOG" \
        || fail "$src: the unbind injection did not fail the hard reset"
    reached_reboot || fail "$src: reboot_fallback was not reached (poll rc=$CELL_RC)"
    ok "$src: unbind failure reached reboot_fallback"
done

echo '=== 3: board .6 shape - reboot_fallback finish cut between history and state ==='
fresh; make_torn reboot_fallback reboot_fallback SUCCEEDED 0
prepare_sysfs 1 1; run_hard_reset operator
grep -Fq "action=reboot_fallback counter repaired before begin: previous request $TORN_ID SUCCEEDED rc=0" "$PIM_CAMERA_ACTION_LOG" \
    || fail "the torn reboot_fallback counter was not repaired"
reached_reboot || fail "the torn reboot_fallback counter blocked the escalation (poll rc=$CELL_RC)"
[ "$(counters)" = '[2,2,0,0,"SUCCEEDED"]' ] || fail "reboot_fallback counters after the repair: $(counters)"
ok "the torn finish is completed from its history once, and the escalation reboots"

echo '=== 4: issue path shape - hard reset FAILED, then reboot_fallback finish cut, in one request ==='
fresh; make_torn reboot_fallback camera_hard_reset SUCCEEDED 0 camera_hard_reset
prepare_sysfs 1 1; run_hard_reset monitor
grep -Fq "counter repaired before begin: previous request $TORN_ID SUCCEEDED rc=0" "$PIM_CAMERA_ACTION_LOG" \
    || fail "the two-action torn request was not repaired"
reached_reboot || fail "the two-action torn request blocked the escalation (poll rc=$CELL_RC)"
ok "a torn reboot_fallback after a failed hard reset in the same request is repaired"

echo '=== 5: torn finish of a failed reboot_fallback ==='
fresh; make_torn reboot_fallback reboot_fallback FAILED 1
prepare_sysfs 1 1; run_hard_reset operator
grep -Fq "counter repaired before begin: previous request $TORN_ID FAILED rc=1" "$PIM_CAMERA_ACTION_LOG" \
    || fail "the torn failed reboot_fallback was not repaired"
reached_reboot || fail "the torn failed reboot_fallback blocked the escalation (poll rc=$CELL_RC)"
[ "$(counters)" = '[2,1,1,0,"SUCCEEDED"]' ] || fail "reboot_fallback counters after the repair: $(counters)"
ok "a torn failure counts once as a failure"

echo '=== 6: a counter that cannot be repaired still fails closed, with a reason ==='
fresh; make_torn reboot_fallback reboot_fallback SUCCEEDED 0
rm -f "$(_cr_history_file "$TORN_ID")"
prepare_sysfs 1 1; run_hard_reset operator
! reached_reboot || fail "a counter without its history must not be repaired"
grep -Fq "action=reboot_fallback aborted: counter begin failed rc=70 request=$CELL_ID" "$PIM_CAMERA_ACTION_LOG" \
    || fail "the counter begin failure left no reason in the log"
ok "an unrepairable counter logs why reboot_fallback did not start"

grep -Fq "aborted: counter begin failed rc=70 request=$CELL_ID counter_last=$TORN_ID/RUNNING" "$PIM_CAMERA_ACTION_LOG" \
    || fail "the counter begin failure did not name the counter's last request"
ok "the failure names the counter slot that blocked it"

echo '=== 6b: a torn slot whose request is not closed yet is not repaired ==='
fresh; cut_finish reboot_fallback reboot_fallback SUCCEEDED 0
rep_rc=0; _cr_counter_torn_finish_state "$(cat "$(_cr_state_file)")" reboot_fallback >/dev/null || rep_rc=$?
[ "$rep_rc" -eq 1 ] || fail "an unclosed request's torn slot: repair rc=$rep_rc, want 1"
ok "a torn slot of a request that is still open is not repaired"

echo '=== 6c: a torn finish whose owner is still alive is not repaired ==='
# 같은 부팅·같은 소유자에서 요청만 부팅 정리 모양(FAILED rc 70 interrupted)으로 바꾼다.
# 이 칸에서 수리를 막는 것은 소유자 생존 검사뿐이다.
fresh; cut_finish reboot_fallback reboot_fallback SUCCEEDED 0
hist=$(_cr_history_file "$TORN_ID")
jq -c --argjson now "$(date +%s)" '.request.status="FAILED" | .request.rc=70 | .request.interrupted=true
    | .request.finished_at=$now | .request.interrupted_reason="interrupted"' "$hist" > "$hist.tmp" && mv "$hist.tmp" "$hist" \
    || fail "could not mark the request interrupted"
rep_rc=0; _cr_counter_torn_finish_state "$(cat "$(_cr_state_file)")" reboot_fallback >/dev/null || rep_rc=$?
[ "$rep_rc" -eq 1 ] || fail "a torn finish was repaired while its owner is still alive (rc=$rep_rc)"
ok "a torn finish whose owner is still alive is not repaired"

echo '=== 6d: a repair is logged even when the same begin fails afterwards ==='
fresh; make_torn reboot_fallback reboot_fallback SUCCEEDED 0
: > "$PIM_CAMERA_CALL_LOG"; : > "$PIM_CAMERA_ACTION_LOG"
export PIM_CAMERA_AUTO_REBOOT=1
CELL_ID=$(cam_request_submit reboot_fallback operator "repair then fail") || fail "submit rc=$?"
CELL_RC=0; PIM_CAMERA_TEST_FAILPOINT=counter_begin_after_history cam_poll_pending_request || CELL_RC=$?
jq -e --arg id "$TORN_ID" '.actions.reboot_fallback | .last_request_id==$id and .last_status=="SUCCEEDED"' "$(_cr_state_file)" >/dev/null \
    || fail "the failpoint run did not keep the repaired counter"
repaired_line=$(grep -n "counter repaired before begin: previous request $TORN_ID SUCCEEDED rc=0" "$PIM_CAMERA_ACTION_LOG" | cut -d: -f1 | head -1)
failed_line=$(grep -n "action=reboot_fallback aborted: counter begin failed" "$PIM_CAMERA_ACTION_LOG" | cut -d: -f1 | head -1)
{ [ -n "$repaired_line" ] && [ -n "$failed_line" ] && [ "$repaired_line" -lt "$failed_line" ]; } \
    || fail "the repair written before a failed begin was not logged first (repaired=${repaired_line:-none} failed=${failed_line:-none})"
ok "a repair written before a failed begin is logged before the failure"

echo '=== 6e: the repair write is guarded by the owner check ==='
fresh; make_torn reboot_fallback reboot_fallback SUCCEEDED 0
before=$(sha256sum < "$(_cr_state_file)")
rid=$(cam_request_submit reboot_fallback operator "repair guard") || fail "submit rc=$?"
cam_request_claim || fail "claim rc=$?"
cam_request_transition QUIESCING || fail "QUIESCING rc=$?"
cam_request_transition RUNNING || fail "RUNNING rc=$?"
repair_rc=0; PIM_CAMERA_TEST_OWNER_ROLLOVER=counter_repair cam_action_counter_begin reboot_fallback "$rid" || repair_rc=$?
[ "$repair_rc" -eq 69 ] || fail "an owner change before the repair write: begin rc=$repair_rc, want 69"
[ "$(sha256sum < "$(_cr_state_file)")" = "$before" ] || fail "the repair was written after the owner changed"
ok "the repair is not written once the owner has changed"

echo '=== 7: a hard reset after a mid-way failure passes already-unbound devices ==='
fresh; prepare_sysfs 0 1; run_hard_reset operator
! grep -q 'step failed: action=camera_hard_reset step=unbind_' "$PIM_CAMERA_ACTION_LOG" \
    || fail "already-unbound capture devices failed the hard reset"
grep -Fq "unbind skipped: 32e00000.isi:cap_device is not bound to any driver" "$PIM_CAMERA_ACTION_LOG" || fail "the skipped unbind was not logged"
grep -q '^modprobe max9296' "$PIM_CAMERA_CALL_LOG" || fail "the hard reset did not reach the module load"
ok "already-unbound devices do not stop the hard reset"

echo '=== 7b: a device bound to another driver is not taken for already-unbound ==='
# 드라이버 이름 판별이 내장 이름으로 떨어졌는데 장치는 -ext 드라이버에 붙어 있는 경우(보드 .6 의 실제
# 배치). 내장 이름 폴더에는 장치가 없지만 장치 폴더의 driver 링크가 있으므로 예전처럼 멈춰야 한다.
fresh; prepare_sysfs 0 1
mkdir -p "$DRV/isi-capture-ext" "$PIM_CAMERA_SYSFS_ROOT/bus/platform/devices/32e00000.isi:cap_device"
ln -s "$DRV/isi-capture-ext" "$PIM_CAMERA_SYSFS_ROOT/bus/platform/devices/32e00000.isi:cap_device/driver"
run_hard_reset operator
grep -Fq "step failed: action=camera_hard_reset step=unbind_cap:32e00000.isi:cap_device rc=1" "$PIM_CAMERA_ACTION_LOG" \
    || fail "a device bound to another driver was skipped as already unbound"
! grep -q "unbind skipped: 32e00000.isi:cap_device" "$PIM_CAMERA_ACTION_LOG" || fail "the bound device was logged as skipped"
ok "a device bound to another driver still fails the unbind"

echo '=== 8: a write-guard failure is not taken for an already-unbound device ==='
# 장치는 어느 드라이버에도 없고 unbind 쓰기는 보호에서 막힌다 — 재확인만이 실패를 지킨다.
prepare_sysfs 0 1
guard_rc=0
( export PIM_CAMERA_BOOT_ID_FILE="$WORK/no-such-boot"; _cra_unbind "$PIM_CAMERA_RUNTIME_JSON" "$DRV/isi-capture" 32e00000.isi:cap_device ) || guard_rc=$?
[ "$guard_rc" -eq 69 ] || fail "the write guard failure was swallowed (rc=$guard_rc)"
ok "the write guard failure still stops the unbind"

echo '=== 9: liveness counts a torn gstapp_restart from its history and writes nothing ==='
for case in "SUCCEEDED 0 0" "FAILED 4 1"; do
    read -r st code want <<<"$case"
    fresh; make_torn gstapp_restart gstapp_restart "$st" "$code"
    before=$(sha256sum < "$(_cr_state_file)")
    live_rc=0; out=$(_cl_gstapp_failures) || live_rc=$?
    { [ "$live_rc" -eq 0 ] && [ "$out" = "$want" ]; } || fail "liveness failures rc=$live_rc out=${out:-<empty>} want=$want ($st)"
    [ "$(sha256sum < "$(_cr_state_file)")" = "$before" ] || fail "liveness wrote the state"
    ok "liveness reads $want consecutive failure(s) after a torn $st"
done

echo "hard reset escalation: PASS"
