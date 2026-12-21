#!/usr/bin/env bash
# Bounded process liveness and ordered stop under the cam-operate owner.

PIM_LIB="${PIM_LIB:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
PIM_BIN="${PIM_BIN:-$(cd "$PIM_LIB/../bin" && pwd)}"
PIM_CAMERA_SYSTEMCTL="${PIM_CAMERA_SYSTEMCTL:-systemctl}"
PIM_CAMERA_KILL="${PIM_CAMERA_KILL:-kill}"
PIM_CAMERA_VCM_COMMAND="${PIM_CAMERA_VCM_COMMAND:-vcm}"
PIM_CAMERA_V4L2_CTL="${PIM_CAMERA_V4L2_CTL:-v4l2-ctl}"
PIM_CAMERA_DEVICE_ROOT="${PIM_CAMERA_DEVICE_ROOT:-/dev}"
PIM_CAMERA_BG_FLAG_FILE="${PIM_CAMERA_BG_FLAG_FILE:-/tmp/bg_chk_flag.bin}"
PIM_CAMERA_INIT_FLAG="${PIM_CAMERA_INIT_FLAG:-/tmp/init_cam_flag}"
PIM_CAMERA_RESTART_FLAG="${PIM_CAMERA_RESTART_FLAG:-/tmp/restart_flag}"
PIM_CAMERA_LIVENESS_ESCALATION_THRESHOLD="${PIM_CAMERA_LIVENESS_ESCALATION_THRESHOLD:-5}"
PIM_CAMERA_LIVENESS_GRACE_SEC="${PIM_CAMERA_LIVENESS_GRACE_SEC:-12}"
PIM_CAMERA_LIVENESS_GRACE_BYPASSES="${PIM_CAMERA_LIVENESS_GRACE_BYPASSES:-2}"
PIM_CAMERA_STOP_WAIT_SEC="${PIM_CAMERA_STOP_WAIT_SEC:-5}"
PIM_CAMERA_LIVENESS_START_WAIT_SEC="${PIM_CAMERA_LIVENESS_START_WAIT_SEC:-30}"
PIM_CAMERA_LIVENESS_BG_RESTART_ATTEMPTS="${PIM_CAMERA_LIVENESS_BG_RESTART_ATTEMPTS:-3}"
PIM_CAMERA_LIVENESS_QUIESCED="${PIM_CAMERA_LIVENESS_QUIESCED:-0}"
PIM_CAMERA_LIVENESS_GRACE_UNTIL="${PIM_CAMERA_LIVENESS_GRACE_UNTIL:-0}"
PIM_CAMERA_LIVENESS_GRACE_USES="${PIM_CAMERA_LIVENESS_GRACE_USES:-0}"
# Consecutive BG restart attempts since BG was last seen present.  0 means BG is
# not currently known absent; the cap plus one marks "gave up, already said so".
_CL_BG_ATTEMPTS=0
# Remembers that the BG candidate scan is uninspectable, so a standing /proc
# problem is reported once rather than on every tick.
_CL_BG_SCAN_ERROR=0
# Remembers that the absence has already been announced.  The attempt counter
# cannot serve as that flag: a refused launch deliberately leaves it at zero, so
# gating the warning on it would re-announce the same absence on every tick.
_CL_BG_ABSENT_LOGGED=0
# The BG process a full candidate scan last found (pid, /proc start time, and the
# checker path it was matched against).  The scan opens every /proc entry - about
# 90 ms of CPU per tick on the board (#286) - so a later tick first re-checks only
# this process and scans again on any mismatch.
_CL_BG_CACHE_PID=""
_CL_BG_CACHE_START=""
_CL_BG_CACHE_PATH=""
# Last BG disconnect flag value reported by the gate, and when.  The gate runs on
# every tick, so a standing flag is reported once per repeat interval.
_CL_DISCONNECT_LOG_RAW=""
_CL_DISCONNECT_LOG_TS=0
_CL_DISCONNECT_SEEN_RAW=""

if ! declare -F cam_owner_assert >/dev/null 2>&1; then
    # shellcheck source=/dev/null
    source "$PIM_LIB/cam_recovery.sh"
fi
if ! declare -F cam_validate_runtime >/dev/null 2>&1; then
    # shellcheck source=/dev/null
    source "$PIM_LIB/cam_recovery_actions.sh"
fi
if ! declare -F cam_mark_degraded >/dev/null 2>&1; then
    # shellcheck source=/dev/null
    source "$PIM_LIB/cam_operate_control.sh"
fi

_cl_now() {
    if [ -n "${PIM_CAMERA_LIVENESS_NOW:-}" ]; then printf '%s\n' "$PIM_CAMERA_LIVENESS_NOW"; else date +%s; fi
}

_cl_stop_event() { :; }

cam_liveness_init() {
    PIM_CAMERA_LIVENESS_QUIESCED=0
    PIM_CAMERA_LIVENESS_GRACE_UNTIL=0
    PIM_CAMERA_LIVENESS_GRACE_USES=0
    export PIM_CAMERA_LIVENESS_QUIESCED PIM_CAMERA_LIVENESS_GRACE_UNTIL PIM_CAMERA_LIVENESS_GRACE_USES
}

cam_liveness_quiesce() {
    PIM_CAMERA_LIVENESS_QUIESCED=1
    export PIM_CAMERA_LIVENESS_QUIESCED
    _cl_stop_event liveness_quiesced
}

_CL_GUARD_CACHE_KEY=""
_CL_GUARD_CACHE_VAL=""
_cl_active_guard_locked() {
    local owner boot stamp key fields pid start actual owner_file pending_file active_file
    # 감시 루프가 바퀴마다 지나므로 cat·명령 치환 대신 내장 read 로 읽는다(#286). 열 수 없으면 예전처럼 69,
    # 끝의 줄바꿈을 모두 떼는 것도 $(cat) 과 같다. boot_id 는 37바이트라 4096자 한도에 닿지 않는다.
    [ -r "$PIM_CAMERA_BOOT_ID_FILE" ] && [ ! -d "$PIM_CAMERA_BOOT_ID_FILE" ] || return 69
    boot=
    { IFS= read -r -N 4096 boot < "$PIM_CAMERA_BOOT_ID_FILE"; } 2>/dev/null || :
    boot=${boot%"${boot##*[!$'\n']}"}
    _cr_owner_file_into owner_file
    stamp=$(stat -c '%d:%i:%s:%y' "$owner_file" 2>/dev/null) || stamp=""
    key=""
    [ -z "$stamp" ] || key="$stamp|$boot|${PIM_CAMERA_OWNER_BOOT_ID:-}|${PIM_CAMERA_OWNER_INVOCATION:-}|${PIM_CAMERA_OWNER_PID:-}|${PIM_CAMERA_OWNER_PROC_START_TIME:-}|${PIM_CAMERA_OWNER_TOKEN:-}|${PIM_CAMERA_OWNER_CREATED_AT:-}"
    if [ -n "$key" ] && [ "$key" = "$_CL_GUARD_CACHE_KEY" ] && [ -n "$_CL_GUARD_CACHE_VAL" ]; then
        fields=$_CL_GUARD_CACHE_VAL
    else
        owner=$(_cr_owner_json) || return 69
        fields=$(_cr_owner_monitor_snapshot "$owner" "$boot") || return 69
        [ -n "$fields" ] || return 69
        _CL_GUARD_CACHE_KEY=$key
        _CL_GUARD_CACHE_VAL=$fields
    fi
    { IFS= read -r pid; IFS= read -r start; } <<<"$fields"
    _cr_proc_start_into actual "$pid"
    [ -n "$actual" ] && [ "$actual" = "$start" ] || return 69
    [ "$PIM_CAMERA_LIVENESS_QUIESCED" != 1 ] || return 69
    _cr_pending_file_into pending_file
    _cr_active_file_into active_file
    [ ! -e "$pending_file" ] && [ ! -e "$active_file" ] || return 75
    cam_validate_runtime "$PIM_CAMERA_RUNTIME_JSON" || return $?
}

_cl_active_guard() { _cr_lock_call _cl_active_guard_locked; }

declare -gA _CL_PROCESS_PID_CACHE=()
declare -gA _CL_PROCESS_START_CACHE=()
_cl_process_snapshot() {
    local name=$1 pid=$2 comm stat tail
    local -a fields
    _CL_PROCESS_SNAPSHOT_START=
    [[ $pid =~ ^[0-9]+$ ]] || return 1
    { IFS= read -r comm < "$PIM_CAMERA_PROC_ROOT/$pid/comm"; } 2>/dev/null || return 1
    [ "$comm" = "$name" ] || return 1
    { IFS= read -r stat < "$PIM_CAMERA_PROC_ROOT/$pid/stat"; } 2>/dev/null || return 1
    tail=${stat##*) }
    read -r -a fields <<<"$tail"
    [ "${#fields[@]}" -ge 20 ] && [[ ${fields[19]} =~ ^[0-9]+$ ]] || return 1
    _CL_PROCESS_SNAPSHOT_START=${fields[19]}
}

_cl_process_status() {
    local name=$1 rc pids pid cached_pid cached_start
    [ -n "$name" ] || return 64
    cached_pid=${_CL_PROCESS_PID_CACHE[$name]:-}
    cached_start=${_CL_PROCESS_START_CACHE[$name]:-}
    if [ -n "$cached_pid" ] && [ -n "$cached_start" ] &&
       _cl_process_snapshot "$name" "$cached_pid" &&
       [ "$_CL_PROCESS_SNAPSHOT_START" = "$cached_start" ]; then
        return 0
    fi
    if pids=$(pgrep -x "$name" 2>/dev/null); then
        while IFS= read -r pid; do
            if _cl_process_snapshot "$name" "$pid"; then
                _CL_PROCESS_PID_CACHE["$name"]=$pid
                _CL_PROCESS_START_CACHE["$name"]=$_CL_PROCESS_SNAPSHOT_START
                break
            fi
        done <<<"$pids"
        return 0
    else
        rc=$?
    fi
    [ "$rc" -eq 1 ] && return 1
    return "$rc"
}

_cl_ord_status() {
    cam_ord_service_status
}

_cl_restart_ord_locked() {
    _cr_test_owner_rollover liveness_ord || return 69
    _cl_active_guard_locked || return $?
    "$PIM_CAMERA_SYSTEMCTL" restart ord-operate.service
}
cam_liveness_restart_ord() { _cr_lock_call _cl_restart_ord_locked; }

_cl_restart_vcm_locked() {
    local path=$1
    _cr_test_owner_rollover liveness_vcm || return 69
    _cl_active_guard_locked || return $?
    (
        exec {fd}>&-
        if [ -n "${PIM_CAMERA_TEST_VCM_PRE_EXEC_HOOK:-}" ]; then
            "$PIM_CAMERA_TEST_VCM_PRE_EXEC_HOOK" || exit $?
        fi
        _cl_active_guard_locked || exit $?
        exec "$path"
    ) &
    _cl_wait_named_process vcm "$PIM_CAMERA_LIVENESS_START_WAIT_SEC"
}
cam_liveness_restart_vcm() {
    local path
    path=$(command -v "$PIM_CAMERA_VCM_COMMAND") || return 127
    _cr_lock_call _cl_restart_vcm_locked "$path"
}

# The launch is fire-and-forget: the next tick decides whether it worked, so the
# recovery lock is held only for the guard checks and the fork, not for a start
# timeout.  BG absence is not counted toward the camera failure escalation that
# ORD and VCM feed, because an external kill of BG is not a camera fault.
_cl_restart_bg_locked() {
    local bg=$1 delay=$2
    _cr_test_owner_rollover liveness_bg || return 69
    _cl_active_guard_locked || return $?
    # The decision above is the only guarded one, and it is made while this
    # function holds the recovery lock.  The child re-checks nothing: the parent
    # releases the lock the moment it returns, so a second _cl_active_guard_locked
    # in the child would read the lease files with no mutual exclusion and only
    # look like a guard.  Having the child take the lock itself is worse - every
    # other holder uses flock -n, so a launching BG would turn concurrent
    # recovery calls into spurious rc 75.  What remains is the microseconds
    # between the guarded decision and exec, which is inherent to launching
    # asynchronously and is the price of not holding the lock for a start wait.
    ( exec {fd}>&-; exec "$bg" "$delay" >/dev/null 2>&1 ) &
}

# The delay is resolved here rather than by the tick: cam_runtime_app_delay
# fails when .VHL_CAM.app_delay is not a bare integer, and the tick must keep
# detecting a dead camera app whatever that field holds.
cam_liveness_restart_bg() {
    local bg info delay
    bg=$(cam_bg_checker_path) || return $?
    info=$(cam_runtime_app_delay "$PIM_CAMERA_RUNTIME_JSON") || return $?
    IFS=$'\t' read -r _ delay <<<"$info"
    [[ $delay =~ ^[0-9]+$ ]] || return 64
    _cr_lock_call _cl_restart_bg_locked "$bg" "$delay"
}

# True when the BG remembered from an earlier scan is still that same process:
# its argv still matches the current checker path exactly as the scan requires
# (cam_bg_argv_matches), and its start time is unchanged, so a recycled pid or a
# process that exec'd into something else is not taken for BG.  Builtin reads
# only; any doubt - nothing remembered, another checker path, an unreadable or
# vanished entry - answers false and the caller runs the full scan as before.
_cl_bg_cached_present() {
    local bg=$1 root=${PIM_CAMERA_PROCESS_ROOT:-/proc} pid=$_CL_BG_CACHE_PID stat tail
    [ -n "$pid" ] && [ -n "$_CL_BG_CACHE_START" ] && [ "$_CL_BG_CACHE_PATH" = "$bg" ] || return 1
    cam_bg_argv_matches "$root/$pid/cmdline" "$bg" 2>/dev/null || return 1
    # Same read and field as cam_process_start_time, without its subshell.
    stat=
    { IFS= read -r -d '' stat < "$root/$pid/stat"; } 2>/dev/null || :
    [ -n "$stat" ] || return 1
    tail=${stat##*) }
    set -- $tail
    [ "$#" -ge 20 ] && [ "${20}" = "$_CL_BG_CACHE_START" ]
}

# Reached only on the branch where the camera app is alive.  When the app is
# down the existing gstapp recovery runs start_cam.sh, which starts whichever of
# the two is absent, so BG is already covered there; restarting it from here as
# well would start the app outside cam_liveness_gstapp_gate and bypass its
# thresholds.
_cl_bg_tick() {
    local bg rc cap=${PIM_CAMERA_LIVENESS_BG_RESTART_ATTEMPTS:-3}
    # Same guard as the start-wait timeout: an unset or non-numeric override
    # falls back instead of aborting the tick under `set -u`.
    [[ $cap =~ ^[0-9]+$ ]] || cap=3
    bg=$(cam_bg_checker_path) || return $?
    rc=0
    if ! _cl_bg_cached_present "$bg"; then
        _CL_BG_CACHE_PID=""
        CAM_BG_CHECKER_FIRST_RECORD=""
        cam_bg_checker_present "$bg" || rc=$?
        # Remember the first process the scan matched, so the next tick can skip
        # the scan while it lives.  A stubbed checker that leaves no record simply
        # means nothing is remembered.
        if [ "$rc" -eq 0 ] && [ -n "${CAM_BG_CHECKER_FIRST_RECORD:-}" ]; then
            read -r _CL_BG_CACHE_PID _CL_BG_CACHE_START <<<"$CAM_BG_CHECKER_FIRST_RECORD"
            _CL_BG_CACHE_PATH=$bg
        fi
    fi
    if [ "$rc" -eq 0 ]; then
        [ "$_CL_BG_ABSENT_LOGGED" -eq 0 ] || _cra_log notice "liveness: BG checker is present again"
        _CL_BG_ATTEMPTS=0
        _CL_BG_SCAN_ERROR=0
        _CL_BG_ABSENT_LOGGED=0
        return 0
    fi
    # rc 2 is an inspection error, never an absence - and not a camera fault
    # either.  Returning it as the tick's own rc makes the monitor log a
    # liveness failure every two seconds for something only the BG scan saw, so
    # say it once per transition and leave the tick successful.
    if [ "$rc" -ne 1 ]; then
        [ "$_CL_BG_SCAN_ERROR" -eq 1 ] || _cra_log warning "liveness: BG checker scan could not be inspected (rc $rc)"
        _CL_BG_SCAN_ERROR=1
        return 0
    fi
    _CL_BG_SCAN_ERROR=0
    # BG_Check_for_pim.sh exits 64 when jq is missing or the runtime is invalid,
    # so a restart can fail every time.  Retrying unbounded would relaunch on
    # every tick for the life of the daemon, so stop after the cap and say so
    # once; the count resets as soon as BG is seen present again.
    if [ "$_CL_BG_ATTEMPTS" -ge "$cap" ]; then
        if [ "$_CL_BG_ATTEMPTS" -eq "$cap" ]; then
            _cra_log warning "liveness: BG checker still absent after $cap restart attempts; not retrying until it reappears"
            _CL_BG_ATTEMPTS=$((cap + 1))
        fi
        return 0
    fi
    if [ "$_CL_BG_ABSENT_LOGGED" -eq 0 ]; then
        _cra_log warning "liveness: BG checker absent while the camera app is alive; restarting"
        _CL_BG_ABSENT_LOGGED=1
    fi
    # Only a refusal that can clear on its own goes uncharged: the recovery lock
    # held elsewhere (75), or a lease appearing between this tick's guard and
    # the launch (69).  Everything else is charged, the started launch included.
    # A refusal that repeats identically every tick would otherwise leave the
    # budget at zero forever - the runtime validator imposes nothing on
    # .VHL_CAM.app_delay, so a value no starter accepts passes validation and
    # fails cam_runtime_app_delay on every call - and the tick runs every two
    # seconds, so that is a jq and a syslog line each time for the life of the
    # daemon.
    rc=0; cam_liveness_restart_bg || rc=$?
    case "$rc" in
        75|69) ;;
        *) _CL_BG_ATTEMPTS=$((_CL_BG_ATTEMPTS + 1)) ;;
    esac
    return 0
}

_cl_wait_named_process() {
    local name=$1 timeout=$2 elapsed=0 rc
    [[ $timeout =~ ^[0-9]+$ ]] || timeout=1
    while :; do
        rc=0; _cl_process_status "$name" || rc=$?
        [ "$rc" -ne 0 ] || return 0
        [ "$rc" -eq 1 ] || return "$rc"
        [ "$elapsed" -lt "$timeout" ] || return 1
        sleep 1
        elapsed=$((elapsed + 1))
    done
}

_cl_note_failure_locked() {
    local target=$1 state next boot invocation
    _cr_test_owner_rollover liveness_degraded || return 69
    _cl_active_guard_locked || return $?
    if [ -e "$(_cr_service_file)" ]; then
        state=$(cat "$(_cr_service_file)" 2>/dev/null) || return 70
        _coc_state_schema <<<"$state" || return 70
    else
        state=$(_coc_state_default) || return $?
    fi
    boot=$(_coc_boot_id) || return 70
    invocation=$(_coc_invocation_id) || return 69
    next=$(jq -c --arg boot "$boot" --arg invocation "$invocation" --arg target "$target" \
      '.schema=1 | .last_boot_id=$boot | .last_invocation_id=$invocation | .dirty=false | .degraded_reason="liveness_start_failed" | .degraded_target=$target' <<<"$state") || return 70
    _cl_active_guard_locked || return $?
    _coc_write_state "$next" || return $?
    _cl_active_guard_locked || return $?
    _cr_owner_set_lifecycle_locked DEGRADED
}
cam_liveness_note_failure() { _cr_lock_call _cl_note_failure_locked "$1"; }

_cl_handle_operation_flags() {
    local now
    if [ -e "$PIM_CAMERA_RESTART_FLAG" ]; then
        now=$(_cl_now) || return 1
        PIM_CAMERA_LIVENESS_GRACE_UNTIL=$((now + PIM_CAMERA_LIVENESS_GRACE_SEC))
        PIM_CAMERA_LIVENESS_GRACE_USES=0
        export PIM_CAMERA_LIVENESS_GRACE_UNTIL PIM_CAMERA_LIVENESS_GRACE_USES
        return 1
    fi
    [ ! -e "$PIM_CAMERA_INIT_FLAG" ] || return 1
    return 0
}

_cl_disconnect_clear() {
    local raw
    _CL_DISCONNECT_SEEN_RAW=""
    [ -e "$PIM_CAMERA_BG_FLAG_FILE" ] || { _CL_DISCONNECT_LOG_RAW=""; return 0; }
    raw=$(tr -d '\r\n' < "$PIM_CAMERA_BG_FLAG_FILE") || return 1
    _CL_DISCONNECT_SEEN_RAW=$raw
    [[ $raw =~ ^[0-9]+$ ]] || return 1
    [ $((raw & 15)) -eq 0 ] || return 1
    # A clear sample ends the reported episode, so the same value recurring is logged again.
    _CL_DISCONNECT_LOG_RAW=""
}

# Leaves a trace when the BG disconnect flag is why the gate refuses (#213), so a
# dead gstApp that is not being restarted is not silent.  Never changes a verdict.
# Reports the value _cl_disconnect_clear judged, not a fresh read of the file.
_cl_disconnect_log() {
    local raw=$_CL_DISCONNECT_SEEN_RAW now repeat=${PIM_CAMERA_LIVENESS_DISCONNECT_LOG_REPEAT_SEC:-60}
    [[ $repeat =~ ^[0-9]+$ ]] || repeat=60
    now=$(_cl_now) || now=0
    if [ "$raw" != "$_CL_DISCONNECT_LOG_RAW" ] || [ $((now - _CL_DISCONNECT_LOG_TS)) -ge "$repeat" ]; then
        _CL_DISCONNECT_LOG_RAW=$raw
        _CL_DISCONNECT_LOG_TS=$now
        logger -p local0.notice "[CAM][cam_liveness] skip gstApp recovery: BG disconnect flag=$raw" 2>/dev/null
    fi
    return 0
}

_cl_video_present() {
    [ -e "$PIM_CAMERA_DEVICE_ROOT/video3" ] || [ -e "$PIM_CAMERA_DEVICE_ROOT/video4" ]
}

_cl_subdev_ready() {
    local command_path ch enabled subdev ctrl tried=0 now
    command_path=$(command -v "$PIM_CAMERA_V4L2_CTL" 2>/dev/null) || return 0
    for ch in 0 1 2 3; do
        enabled=$(jq -r --argjson ch "$ch" '
          if $ch < 2 then .VHL_CAM.i2c2["ch\($ch)"].enable // false
          else .VHL_CAM.i2c1["ch\($ch)"].enable // false end
        ' "$PIM_CAMERA_RUNTIME_JSON") || return 1
        [ "$enabled" = true ] || continue
        tried=1
        if [ "$ch" -lt 2 ]; then
            subdev=$(jq -r '.VHL_CAM.v4l_map.csi0_subdev // .VHL_CAM.v4l_map.csi0_video // .VHL_CAM.device_map.csi0_subdev // .VHL_CAM.device_map.csi0_video // 2' "$PIM_CAMERA_RUNTIME_JSON") || return 1
        else
            subdev=$(jq -r '.VHL_CAM.v4l_map.csi1_subdev // .VHL_CAM.v4l_map.csi1_video // .VHL_CAM.device_map.csi1_subdev // .VHL_CAM.device_map.csi1_video // 3' "$PIM_CAMERA_RUNTIME_JSON") || return 1
        fi
        [[ $subdev =~ ^[0-9]+$ ]] || return 1
        ctrl="ae_on_ch$ch"
        "$command_path" -d "$PIM_CAMERA_DEVICE_ROOT/v4l-subdev$subdev" --get-ctrl="$ctrl" >/dev/null 2>&1 && return 0
    done
    [ "$tried" -eq 1 ] || return 0
    now=$(_cl_now) || return 1
    if [ "$now" -le "$PIM_CAMERA_LIVENESS_GRACE_UNTIL" ] && [ "$PIM_CAMERA_LIVENESS_GRACE_USES" -lt "$PIM_CAMERA_LIVENESS_GRACE_BYPASSES" ]; then
        PIM_CAMERA_LIVENESS_GRACE_USES=$((PIM_CAMERA_LIVENESS_GRACE_USES + 1))
        export PIM_CAMERA_LIVENESS_GRACE_USES
        return 0
    fi
    return 1
}

cam_liveness_gstapp_gate() {
    local enabled
    _cl_active_guard || return $?
    enabled=$(jq -r '[.VHL_CAM.i2c2.ch0.enable // false,.VHL_CAM.i2c2.ch1.enable // false,.VHL_CAM.i2c1.ch2.enable // false,.VHL_CAM.i2c1.ch3.enable // false] | any(. == true)' "$PIM_CAMERA_RUNTIME_JSON") || return 64
    [ "$enabled" = true ] || return 1
    _cl_disconnect_clear || { _cl_disconnect_log; return 1; }
    _cl_video_present || return 1
    _cl_subdev_ready
}

_cl_gstapp_failures() {
    local state action id status history terminal result filled
    [ -e "$(_cr_state_file)" ] || { printf '0\n'; return 0; }
    state=$(cat "$(_cr_state_file)" 2>/dev/null) || return 70
    _cr_state_valid <<<"$state" || return 70
    action=$(jq -c '.actions.gstapp_restart' <<<"$state") || return 70
    id=$(jq -r '.last_request_id // ""' <<<"$action") || return 70
    if [ -z "$id" ]; then
        jq -e '. == {attempted:0,succeeded:0,failed:0,consecutive_failures:0,last_request_id:null,last_started_at:null,last_finished_at:null,last_status:null,last_rc:null}' >/dev/null <<<"$action" || return 70
    else
        _cr_counter_finish_state_action_valid "$state" gstapp_restart "$id" || return 70
        status=$(jq -r '.last_status' <<<"$action") || return 70
        if [ "$status" = RUNNING ]; then
            if ! _cr_counter_begin_prior_interruption_valid "$state" gstapp_restart "$id" true 2>/dev/null; then
                # 직전 gstapp_restart 의 finish 가 history 와 state 사이에서 끊겼으면(이슈 #276) history 로
                # 채운 값을 읽는다. 쓰지는 않는다 — 파일은 다음 counter_begin 이 잠금 안에서 고친다.
                filled=$(_cr_counter_torn_finish_state "$state" gstapp_restart) || return 70
                jq -rn --argjson state "$filled" '$state.actions.gstapp_restart.consecutive_failures'
                return
            fi
        else
            history=$(cat "$(_cr_history_file "$id")" 2>/dev/null) || return 70
            terminal=$(jq -ce '.request | select(type=="object")' <<<"$history") || return 70
            _cr_terminal_request_valid "$terminal" || return 70
            # A reboot that skips ExecStop loses /run, so the startup sweep
            # (cam_reconcile_interrupted) closes the same interruption with reason
            # "interrupted" instead of owner_stale.  As in the RUNNING branch
            # (_cr_counter_begin_prior_interruption_valid), accept it only without a
            # result and with the recorded owner inactive, checked as owner_stale (#193).
            if _cr_legacy_reconciled_interruption_valid "$terminal" && [ ! -e "$(_cr_result_file "$id")" ]; then
                terminal=$(jq -c '.interrupted_reason="owner_stale"' <<<"$terminal") || return 70
            fi
            _cr_terminal_interruption_valid "$terminal" || return 70
            # Results live under the RuntimeDirectory (/run, tmpfs) while state and
            # history persist, so a reboot drops exactly this file for the last
            # finished gstapp_restart.  Requiring it then returned 70 on every tick
            # and liveness never resubmitted the restart (issue #149).  As in
            # _cr_counter_begin_prior_interruption_valid, the persistent evidence is
            # sufficient only once the recorded owner is no longer active; a missing
            # result under a live owner still fails closed.
            if [ -e "$(_cr_result_file "$id")" ]; then
                result=$(cat "$(_cr_result_file "$id")" 2>/dev/null) || return 70
                _cr_terminal_result_valid "$result" "$terminal" || return 70
                _cr_terminal_request_result_equal "$terminal" "$result" || return 70
            else
                _cr_reconciled_owner_inactive "$terminal" || return 70
            fi
            _cr_terminal_attribution_valid "$history" "$terminal" "$state" || return 70
            _cr_history_public_state_arithmetic_valid "$history" "$state" "$id" || return 70
        fi
    fi
    jq -r '.actions.gstapp_restart.consecutive_failures' <<<"$state"
}

_cl_request_gstapp_recovery() {
    local failures action=gstapp_restart
    failures=$(_cl_gstapp_failures) || return $?
    [[ $PIM_CAMERA_LIVENESS_ESCALATION_THRESHOLD =~ ^[0-9]+$ ]] || return 64
    [ "$failures" -lt "$PIM_CAMERA_LIVENESS_ESCALATION_THRESHOLD" ] || action=module_reload
    _cr_test_owner_rollover liveness_request || return 69
    _cl_active_guard || return $?
    cam_request_submit "$action" liveness "gstapp process absent" >/dev/null
}

_CL_RUNTIME_APP_KEY=""
_CL_RUNTIME_APP_VAL=""
cam_liveness_tick() {
    local rc app runtime_key
    _cl_active_guard || return $?
    _cl_handle_operation_flags || return 0

    rc=0; _cl_ord_status || rc=$?
    case "$rc" in
        0) ;;
        1)
            rc=0; cam_liveness_restart_ord || rc=$?
            if [ "$rc" -ne 0 ]; then cam_liveness_note_failure ord || return $?; return "$rc"; fi
            ;;
        *) return "$rc" ;;
    esac

    rc=0; _cl_process_status vcm || rc=$?
    case "$rc" in
        0) ;;
        1)
            rc=0; cam_liveness_restart_vcm || rc=$?
            if [ "$rc" -ne 0 ]; then cam_liveness_note_failure vcm || return $?; return "$rc"; fi
            ;;
        *) return "$rc" ;;
    esac

    runtime_key=${_CAM_RUNTIME_VALIDATED_KEY:-}
    # A replaced runtime document is the other way out of the give-up state: an
    # invalid runtime is exactly what makes BG exit 64, so a new validated one
    # re-arms the restart budget instead of leaving BG down for the daemon's life.
    if [ -n "$runtime_key" ] && [ "$runtime_key" != "$_CL_RUNTIME_APP_KEY" ]; then
        _CL_BG_ATTEMPTS=0
    fi
    if [ -n "$runtime_key" ] &&
       [ "$runtime_key" = "$_CL_RUNTIME_APP_KEY" ] &&
       [ -n "$_CL_RUNTIME_APP_VAL" ]; then
        app=$_CL_RUNTIME_APP_VAL
    else
        app=$(cam_runtime_app "$PIM_CAMERA_RUNTIME_JSON") || return $?
        if [ -n "$runtime_key" ]; then
            _CL_RUNTIME_APP_KEY=$runtime_key
            _CL_RUNTIME_APP_VAL=$app
        else
            _CL_RUNTIME_APP_KEY=""
            _CL_RUNTIME_APP_VAL=""
        fi
    fi
    rc=0; _cl_process_status "$app" || rc=$?
    [ "$rc" -ne 0 ] || { _cl_bg_tick; return $?; }
    [ "$rc" -eq 1 ] || return "$rc"
    rc=0; cam_liveness_gstapp_gate || rc=$?
    [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] && return 0; return "$rc"; }
    _cl_active_guard || return $?
    _cl_request_gstapp_recovery
}

# owner 가 이 실행 맥락(PIM_CAMERA_OWNER_* 6값)의 것인가. 예전에는 스키마 jq 1번과 필드마다 1번씩 jq 6번을
# 띄웠다(정지 경로에서 여러 번 불려 보드 정지 한 번에 jq 수십 번). 같은 스키마·6필드 비교(비어 있지 않음, 같음,
# 숫자는 tostring)를 jq 한 번으로 하고 메모에 두는 _cr_owner_matches_exported_context 를 쓴다. 손상된 owner 는
# 예전보다 엄격하게 거른다: 문자열 필드 끝에 개행이 붙어 있으면(예전에는 명령 치환이 깎아 통과) 69, 문서가
# 여러 개인 owner 를 넘겨받은 두 줄 맥락도 69. 정상 기록기(_cr_atomic_write 로 쓰는 한 문서)는 그런 owner 를
# 만들지 않는다. 반대로 맥락 값 자체가 개행으로 끝나면 같은 개행의 owner 를 통과시키는데, 맥락을 세우는 곳
# (_cr_owner_export_fields 의 read -r, adopt 의 $(...), start_cam 전달)은 끝 개행 없이 세운다.
_cl_owner_matches_context() {
    _cr_owner_matches_exported_context "$1"
}

# owner(이번 부팅의 것)의 프로세스가 살아 있는가: live / absent / reused, owner 가 맞지 않으면 69. 이 프로세스가
# 내보낸 owner 맥락(PIM_CAMERA_OWNER_*)과 맞는지는 _cl_owner_matches_context 가 메모된 jq 한 번으로 본다 — 스키마,
# 문서 하나, 여섯 필드가 맥락과 같다(문자열은 바이트까지, pid 는 tostring). 그 뒤로는 맥락 값만 쓴다: boot id
# 파일과 비교하고 /proc 을 본다(메모 밖, 매번). 예전에는 같은 필드를 jq 4번으로 다시 읽었다. capture 의 adopt 를
# 빼면 호출하는 곳은 모두 같은 owner 로 먼저 그 대조를 하므로 여기서는 메모 적중이고, $(...) 안에서도 부모의
# 메모를 읽어 jq 를 띄우지 않는다.
_cl_current_boot_owner_process_state() {
    local owner=$1 boot actual stat_path
    _cl_owner_matches_context "$owner" || return 69
    boot=$(cat "$PIM_CAMERA_BOOT_ID_FILE" 2>/dev/null) || return 69
    [ "$boot" = "$PIM_CAMERA_OWNER_BOOT_ID" ] || return 69
    stat_path="$PIM_CAMERA_PROC_ROOT/$PIM_CAMERA_OWNER_PID/stat"
    [ -e "$stat_path" ] || { printf 'absent\n'; return 0; }
    actual=$(_cr_proc_start "$PIM_CAMERA_OWNER_PID" 2>/dev/null) || return 69
    if [ "$actual" = "$PIM_CAMERA_OWNER_PROC_START_TIME" ]; then
        printf 'live\n'
    else
        printf 'reused\n'
    fi
}

_cl_capture_owner_context() {
    local allow_adopt=${1:-0} systemd_handoff=${2:-0} owner lifecycle
    [ -e "$(_cr_owner_file)" ] || return 0
    owner=$(_cr_owner_json) || return 69
    _cr_owner_schema <<<"$owner" || return 69
    _cr_jq_memo lifecycle "$owner" -r .lifecycle || return 69
    if [ -n "${PIM_CAMERA_OWNER_INVOCATION:-}" ]; then
        _cl_owner_matches_context "$owner" || return 69
    else
        [ "$allow_adopt" = 1 ] || return 69
        PIM_CAMERA_OWNER_BOOT_ID=$(jq -r .boot_id <<<"$owner")
        PIM_CAMERA_OWNER_INVOCATION=$(jq -r .invocation_id <<<"$owner")
        PIM_CAMERA_OWNER_PID=$(jq -r .pid <<<"$owner")
        PIM_CAMERA_OWNER_PROC_START_TIME=$(jq -r .proc_start_time <<<"$owner")
        PIM_CAMERA_OWNER_TOKEN=$(jq -r .token <<<"$owner")
        PIM_CAMERA_OWNER_CREATED_AT=$(jq -r .created_at <<<"$owner")
        export PIM_CAMERA_OWNER_BOOT_ID PIM_CAMERA_OWNER_INVOCATION PIM_CAMERA_OWNER_PID
        export PIM_CAMERA_OWNER_PROC_START_TIME PIM_CAMERA_OWNER_TOKEN PIM_CAMERA_OWNER_CREATED_AT
    fi
    if [ "$systemd_handoff" = 1 ]; then
        _cl_current_boot_owner_process_state "$owner" >/dev/null || return $?
    else
        [ "$lifecycle" = STOPPING ] || _cr_owner_snapshot_live "$owner" || return 69
    fi
}

_cl_stop_begin_locked() {
    local systemd_handoff=${1:-0} owner lifecycle updated current current_lifecycle
    [ -e "$(_cr_owner_file)" ] || { printf 'done\n'; return 0; }
    owner=$(_cr_owner_json) || return 69
    _cl_owner_matches_context "$owner" || return 69
    _cr_jq_memo lifecycle "$owner" -r .lifecycle || return 69
    if [ "$lifecycle" = STOPPING ]; then
        [ "$systemd_handoff" != 1 ] || _cl_current_boot_owner_process_state "$owner" >/dev/null || return $?
        printf 'coordinator\n'
        return 0
    fi
    if [ "$systemd_handoff" = 1 ]; then
        _cl_current_boot_owner_process_state "$owner" >/dev/null || return $?
        _cr_lifecycle_allowed "$lifecycle" STOPPING || return 64
        updated=$(jq -c '.lifecycle="STOPPING" | .updated_at=(now|floor)' <<<"$owner") || return 70
        current=$(_cr_owner_json) || return 69
        _cl_owner_matches_context "$current" || return 69
        _cr_jq_memo current_lifecycle "$current" -r .lifecycle || return 69
        [ "$current_lifecycle" = "$lifecycle" ] || return 69
        _cl_current_boot_owner_process_state "$current" >/dev/null || return $?
        _cr_atomic_write "$(_cr_owner_file)" "$updated" || return 70
    else
        _cr_owner_snapshot_live "$owner" || return 69
        _cr_owner_set_lifecycle_locked STOPPING || return $?
    fi
    printf 'coordinator\n'
}

_cl_wait_owner_removed() {
    local timeout=$PIM_CAMERA_STOP_WAIT_SEC elapsed=0
    [[ $timeout =~ ^[0-9]+$ ]] || timeout=5
    while [ -e "$(_cr_owner_file)" ]; do
        [ "$elapsed" -lt "$timeout" ] || return 75
        sleep 1
        elapsed=$((elapsed + 1))
    done
}

cam_liveness_wait_for_work() {
    local timeout=$PIM_CAMERA_STOP_WAIT_SEC elapsed=0
    [[ $timeout =~ ^[0-9]+$ ]] || timeout=5
    while [ -e "$(_cr_pending_file)" ] || [ -e "$(_cr_active_file)" ]; do
        [ "$elapsed" -lt "$timeout" ] || return 75
        sleep 1
        elapsed=$((elapsed + 1))
    done
    # There is deliberately no job-table wait here.  A consumer we revive is
    # started as a backgrounded subshell that execs its target, and exec does
    # not end the job, so the consumer stayed a running job of this shell for
    # its whole resident life.  Waiting on `jobs -pr` therefore waited for vcm
    # to exit - which it never does - so an ordered stop raised inside this
    # shell, by the TERM/INT/EXIT traps cam_liveness_install_traps sets, spent
    # PIM_CAMERA_STOP_WAIT_SEC and then returned 75 from here, before
    # cam_liveness_stop_managed and before the owner lease was removed.  vcm is
    # the only consumer that was ever a job of this shell: BG is backgrounded
    # inside start_cam.sh, which the monitor runs as a separate executable, and
    # the cam_operate_stop.sh ExecStop path is a fresh process whose job table
    # is empty.  The work this function must actually wait for is a recovery
    # request, and that is what the lease files above record.
}

_cl_stopping_guard() {
    local owner
    owner=$(_cr_owner_json) || return 69
    _cl_owner_matches_context "$owner" || return 69
    _cr_owner_snapshot_lifecycle_in "$owner" STOPPING
}

_cl_signal_daemon_locked() {
    local systemd_handoff=${1:-0} owner process_state stat_path actual
    _cl_stopping_guard || return $?
    if [ "$systemd_handoff" = 1 ]; then
        owner=$(_cr_owner_json) || return 69
        _cl_owner_matches_context "$owner" || return 69
        process_state=$(_cl_current_boot_owner_process_state "$owner") || return $?
        case "$process_state" in
            absent|reused) return 0 ;;
            live) "$PIM_CAMERA_KILL" -TERM "$PIM_CAMERA_OWNER_PID" || return $? ;;
            *) return 70 ;;
        esac
        # 데몬이 루프 끝에 게시한 전경 sleep 에 있으면 trap 은 그 sleep 이 끝나야 돈다 — 그 sleep 도
        # 끝낸다. TERM 이 먼저다: 거꾸로면 sleep 이 끝난 데몬이 trap 없이 다음 명령을 시작할 수 있다.
        _cr_wake_monitor_wait "$PIM_CAMERA_OWNER_PID"
        return 0
    fi
    stat_path="$PIM_CAMERA_PROC_ROOT/$PIM_CAMERA_OWNER_PID/stat"
    [ -e "$stat_path" ] || return 0
    actual=$(_cr_proc_start "$PIM_CAMERA_OWNER_PID" 2>/dev/null) || return 69
    [ "$actual" = "$PIM_CAMERA_OWNER_PROC_START_TIME" ] || return 69
    "$PIM_CAMERA_KILL" -TERM "$PIM_CAMERA_OWNER_PID" || return $?
    _cr_wake_monitor_wait "$PIM_CAMERA_OWNER_PID"
}
cam_liveness_signal_daemon() { _cr_lock_call _cl_signal_daemon_locked; }

cam_liveness_wait_daemon_quiesced() {
    local systemd_handoff=${1:-0} timeout=$PIM_CAMERA_STOP_WAIT_SEC elapsed=0 owner process_state actual stat_path
    [[ $timeout =~ ^[0-9]+$ ]] || timeout=5
    if [ "$systemd_handoff" = 1 ]; then
        while :; do
            owner=$(_cr_owner_json) || return 69
            _cl_owner_matches_context "$owner" || return 69
            process_state=$(_cl_current_boot_owner_process_state "$owner") || return $?
            case "$process_state" in
                absent|reused) return 0 ;;
                live) ;;
                *) return 70 ;;
            esac
            [ "$elapsed" -lt "$timeout" ] || return 75
            sleep 1
            elapsed=$((elapsed + 1))
        done
    fi
    stat_path="$PIM_CAMERA_PROC_ROOT/$PIM_CAMERA_OWNER_PID/stat"
    while :; do
        [ -e "$stat_path" ] || return 0
        actual=$(_cr_proc_start "$PIM_CAMERA_OWNER_PID" 2>/dev/null) || return 69
        [ "$actual" = "$PIM_CAMERA_OWNER_PROC_START_TIME" ] || return 69
        [ "$elapsed" -lt "$timeout" ] || return 75
        sleep 1
        elapsed=$((elapsed + 1))
    done
}

_cl_reconcile_stop_lease_locked() {
    local systemd_handoff=${1:-0} owner process_state stat_path actual
    owner=$(_cr_owner_json) || return 69
    _cl_owner_matches_context "$owner" || return 69
    _cr_owner_snapshot_lifecycle_in "$owner" STOPPING || return 69
    if [ "$systemd_handoff" = 1 ]; then
        process_state=$(_cl_current_boot_owner_process_state "$owner") || return $?
        case "$process_state" in
            absent|reused) _cr_reconcile_abandoned_lease_locked "$owner" ;;
            live) return 75 ;;
            *) return 70 ;;
        esac
        return $?
    fi
    stat_path="$PIM_CAMERA_PROC_ROOT/$PIM_CAMERA_OWNER_PID/stat"
    if [ -e "$stat_path" ]; then
        actual=$(_cr_proc_start "$PIM_CAMERA_OWNER_PID" 2>/dev/null) || return 69
        [ "$actual" != "$PIM_CAMERA_OWNER_PROC_START_TIME" ] || return 75
        return 69
    fi
    _cr_reconcile_abandoned_lease_locked "$owner"
}

cam_liveness_stop_managed() {
    local rc=0
    PIM_CAMERA_STOP_EXECUTOR=1
    export PIM_CAMERA_STOP_EXECUTOR
    cam_stop_process "$PIM_CAMERA_RUNTIME_JSON" gstapp || rc=$?
    if [ "$rc" -eq 0 ]; then cam_stop_process "$PIM_CAMERA_RUNTIME_JSON" pimcam || rc=$?; fi
    if [ "$rc" -eq 0 ]; then cam_stop_process "$PIM_CAMERA_RUNTIME_JSON" bg || rc=$?; fi
    if [ "$rc" -eq 0 ]; then
        _cl_stopping_guard || rc=$?
        [ "$rc" -ne 0 ] || cam_stop_ord "$PIM_CAMERA_RUNTIME_JSON" || rc=$?
    fi
    if [ "$rc" -eq 0 ]; then cam_stop_process "$PIM_CAMERA_RUNTIME_JSON" vcm || rc=$?; fi
    unset PIM_CAMERA_STOP_EXECUTOR
    return "$rc"
}

_cl_finish_stop_locked() {
    local owner
    [ -e "$(_cr_owner_file)" ] || return 0
    owner=$(_cr_owner_json) || return 69
    _cl_owner_matches_context "$owner" || return 69
    _cr_owner_snapshot_lifecycle_in "$owner" STOPPING || return 69
    [ ! -e "$(_cr_pending_file)" ] && [ ! -e "$(_cr_active_file)" ] || return 75
    _cr_remove "$(_cr_owner_file)"
}

_cl_ordered_stop_locked() {
    local external=$1 systemd_handoff=${2:-0} mode
    _cl_capture_owner_context "$external" "$systemd_handoff" || return $?
    mode=$(_cl_stop_begin_locked "$systemd_handoff") || return $?
    case "$mode" in
        done) return 0 ;;
        coordinator) ;;
        *) return 70 ;;
    esac
    _cl_stop_event stopping
    _cl_stop_event intake_closed
    cam_liveness_quiesce || return $?
    if [ "$external" -eq 1 ]; then
        _cl_stop_event daemon_quiesce_signaled
        _cl_signal_daemon_locked "$systemd_handoff" || return $?
        cam_liveness_wait_daemon_quiesced "$systemd_handoff" || return $?
        _cl_stop_event daemon_quiesced
        _cl_reconcile_stop_lease_locked "$systemd_handoff" || return $?
    fi
    cam_liveness_wait_for_work || return $?
    _cl_stop_event action_child_quiesced
    cam_liveness_stop_managed || return $?
    _cl_stop_event managed_stopped
    _cl_stop_event terminal_stop
    _cl_finish_stop_locked || return $?
    _cl_stop_event owner_removed
}

cam_liveness_ordered_stop() {
    local external=0
    [ "${1:-}" != --external ] || external=1
    _cr_lock_call _cl_ordered_stop_locked "$external"
}

_cl_ordered_stop_systemd_locked() {
    local attempts=${PIM_CAMERA_SYSTEMD_STOP_ATTEMPTS:-30} attempt=1 rc
    case "$attempts" in
        [7-9]|1[0-9]|2[0-9]|30) ;;
        *) attempts=30 ;;
    esac
    while [ "$attempt" -le "$attempts" ]; do
        _cl_ordered_stop_locked 1 1
        rc=$?
        [ "$rc" -eq 75 ] || return "$rc"
        [ "$attempt" -lt "$attempts" ] || return 75
        sleep 1
        attempt=$((attempt + 1))
    done
    return 75
}

# ExecStop[1]. 데몬이 루프 끝 전경 sleep 에 있으면 ExecStop[0] 의 TERM 은 그 sleep 이 끝날 때까지 밀리고, 그
# 사이 여기가 복구 잠금을 먼저 잡으면 데몬 trap 의 정지는 잠금을 못 잡아(75) 그냥 끝나고, 여기가 jq 가 많은
# handoff 경로로 정지한다(보드 restart 35.5초, 데몬이 맡으면 17.1초). 그래서 ExecStop[0] 이 TERM 을 보낸 그 주
# pid($MAINPID)의 게시된 sleep 을 먼저 끝내고 0.5초 양보한다 — trap 이 잠금에 닿기까지 보드 실측 10ms 안팎.
# 데몬이 잠금을 잡으면 여기는 그것이 풀릴 때까지 기다린다. 데몬의 정지가 끝났으면 owner 가 없음을 보고 끝나고,
# 아니면 이어받아 마무리한다. 양보한 0.5초보다 넉넉히 잠금 대기를 1초 줄인다(정리 예비 45초 유지).
# 끝낸 sleep 이 없으면(데몬이 sleep 중이 아님, MAINPID 없음) 예전 그대로다.
cam_liveness_ordered_stop_systemd() {
    local _CR_MONITOR_WOKEN=0 lock_wait=75
    if [ -n "${MAINPID:-}" ]; then
        _cr_wake_monitor_wait "$MAINPID"
        if [ "$_CR_MONITOR_WOKEN" = 1 ]; then
            sleep 0.5
            lock_wait=74
        fi
    fi
    _cr_lock_call_wait "$lock_wait" _cl_ordered_stop_systemd_locked
}

# trap 이 read 같은 내장 명령(또는 VAR=x 함수 본문)을 끊으면 그 명령의 임시 환경 안에서 돈다. 데몬이
# IFS=$'\t' read …(GetConfig 등) 도중에 TERM 을 받으면 정지 경로 전체가 탭 IFS 로 돌아, _cr_proc_start 의
# 단어 분할이 /proc stat 을 쪼개지 못하고 빈 값을 낸다 — 살아 있는 데몬을 "owner 가 살아 있지 않음"(69)으로
# 보고 데몬 쪽 정지가 실패했다(보드 재현, 시작 직후 정지 4/4). 정지 경로가 기대는 IFS 를 다 셀 수 없으므로
# trap 에 들어오면 기본 IFS 로 되돌린다.
_cl_trap_signal() {
    local rc=$1 IFS=$' \t\n'
    trap - TERM INT EXIT
    cam_liveness_ordered_stop >/dev/null 2>&1 || :
    exit "$rc"
}

_cl_trap_exit() {
    local rc=$? IFS=$' \t\n'
    trap - TERM INT EXIT
    cam_liveness_ordered_stop >/dev/null 2>&1 || :
    return "$rc"
}

cam_liveness_install_traps() {
    trap '_cl_trap_signal 143' TERM
    trap '_cl_trap_signal 130' INT
    trap '_cl_trap_exit' EXIT
}
