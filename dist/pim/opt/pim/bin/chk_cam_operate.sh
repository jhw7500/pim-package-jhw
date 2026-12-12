#!/bin/bash
if [ "${PIM_CAMERA_TEST_MONITOR_ONCE:-0}" = 1 ]; then
    source "${PIM_LIB:?}/cam_state.sh"
    source "$PIM_LIB/cam_start_policy.sh"
    source "$PIM_LIB/cam_recovery.sh"
    source "$PIM_LIB/cam_recovery_actions.sh"
    source "$PIM_LIB/cam_operate_control.sh"
    source "$PIM_LIB/cam_liveness.sh"
else
    source /opt/pim/lib/cam_state.sh
    source /opt/pim/lib/cam_start_policy.sh
    source /opt/pim/lib/cam_recovery.sh
    source /opt/pim/lib/cam_recovery_actions.sh
    source /opt/pim/lib/cam_operate_control.sh
    source /opt/pim/lib/cam_liveness.sh
    cam_liveness_install_traps
fi

tag=$(basename "$0")
KEY=RST

SD_MOUNT_FLAG_FILE="/dev/shm/sd_mount_flag"
SD_WRITE_DISABLE_FILE_DEFAULT="/tmp/sd_write_disabled"

# Mode B (SD BAD): commit + retention in RAM only
RAM_ONLY_FINAL_PATH_DEFAULT="/dev/shm/recordings"
RAM_CAP_BYTES_DEFAULT=1717986918       # 1.6GiB (warn cap)
RAM_HARD_CAP_BYTES_DEFAULT=2147483648  # 2.0GiB (emergency cap; bypass protect)
RAM_FS_PANIC_PCT_DEFAULT=92            # /dev/shm usage% to trigger panic evict

# Mode A (SD OK): emergency thresholds beyond crit_pct
SD_HARD_CAP_PCT_DEFAULT=99             # SD usage% to bypass session protect (file-level evict)

# Mode A (SD OK): SD retention thresholds
WARN_PCT_DEFAULT=95
CRIT_PCT_DEFAULT=98

# Protect last N sessions from deletion/cleanup
PROTECT_RECENT_SESSIONS_DEFAULT=2

# Stale .part detection without wall-clock (NTP-safe)
PART_STATE_FILE_DEFAULT="/tmp/chk_cam_operate.part_state"
STABLE_WINDOW_SEC_DEFAULT=120
MAINTENANCE_INTERVAL_SEC_DEFAULT=30

BG_FLAG_FILE="/tmp/bg_chk_flag.bin"
RECOVER_REQ_INIT_CAM="/tmp/recover_req_init_cam"

# 아래 *_DEFAULT 값은 패키지 배포 설정(opt/pim/config/ord_vcm_conf.json 의 ETC)과
# update_ordvcmconf.sh 가 채우는 값에 일치시킨다. 세 곳이 어긋나면 설정 키가 없는
# 장비에서 스크립트마다 다른 기준으로 동작하게 되므로 함께 갱신할 것.
FILE_CHECK_DELAY_DEFAULT=10
STARTUP_GRACE_EXTRA_SEC_DEFAULT=10
CAMERA_STARTUP_GRACE_SEC_DEFAULT=25
INIT_COOLDOWN_SEC_DEFAULT=40

startup_grace_extra_sec=$STARTUP_GRACE_EXTRA_SEC_DEFAULT
camera_startup_grace_sec=$CAMERA_STARTUP_GRACE_SEC_DEFAULT
init_cooldown_sec=$INIT_COOLDOWN_SEC_DEFAULT

# If cameras are disconnected, periodically run init_cam.sh to allow recovery
# once cameras are reconnected. Never reboot in disconnect state.
DISCONNECT_INIT_CAM_INTERVAL_SEC_DEFAULT=180
DISCONNECT_INIT_CAM_GRACE_SEC_DEFAULT=60
DISCONNECT_INIT_CAM_STATE_FILE_DEFAULT="/tmp/chk_cam_operate.disconnect_state"

# disconnect 상태가 이 시간(초)을 넘게 지속되면 리부팅으로 에스컬레이션한다.
# 0 = 비활성(위 "Never reboot in disconnect state" 원칙 유지) — 기본값.
#
# 오해 주의: 위 주석대로 disconnect 중 주기적 init_cam 은 '의도된 동작'이다.
# 재연결되면 복구되도록 계속 시도하는 것이고, 반복 자체는 결함이 아니다.
# 여기서 더하는 것은 그 반복의 상한이 아니라, 상태가 끝나지 않을 때의 '탈출구'다 —
# 이 경로는 retry/retry_boot 를 올리지 않아 기존 상한 판정에 걸리지 않으므로
# 사람이 개입하기 전까지 벗어날 수단이 없었다. 필요한 장비에서만 켠다.
DISCONNECT_MAX_SEC_DEFAULT=0
# 에스컬레이션 이력 플래그. 이 디렉터리를 어디로 두느냐가 리부팅 반복 여부를 정한다.
#   /tmp           부팅 시 지워진다 → 조건이 유지되면 DISCONNECT_MAX_SEC 간격으로
#                  반복 리부팅. file_check_reboot 를 켰을 때 기존 retry 경로가
#                  (재부팅 시 카운터가 초기화되어) 반복 리부팅하는 것과 같은 의도다.
#   /var/log/...   재부팅을 넘어 남는다 → 연결이 회복될 때까지 리부팅 1회로 제한.
# 기본은 /tmp. 1회로 묶어야 하는 장비에서만 영구 경로로 바꾼다.
# 어느 쪽이든 플래그를 못 쓰면 이력이 남지 않아 리부팅 루프가 되므로, 쓰기를
# 확인하고 실패하면 에스컬레이션을 건너뛴다.
DISCONNECT_REBOOT_FLAG_DIR="/tmp"
DISCONNECT_REBOOT_FLAG="${DISCONNECT_REBOOT_FLAG_DIR}/cam_disconnect_reboot.flag"

# P2: final-path 진척 telemetry / heartbeat (외부 모니터링용)
FINAL_HEARTBEAT_FILE="/tmp/cam_last_final_ts"
FINAL_HEALTH_FILE="/tmp/cam_final_health"

DISCONNECT_INIT_CAM_STATE_FILE=${DISCONNECT_INIT_CAM_STATE_FILE_DEFAULT}
# 재지 않은 플래그 0 으로 이력을 보존했다는 로그를 이미 남겼으면 1. 같은 창에서 매 회차 찍지 않는다(#216).
DISCONNECT_UNMEASURED_LOGGED=0

SYSFS_LINK_I2C2="/sys/bus/i2c/devices/2-0048/link_status"
SYSFS_LINK_I2C1="/sys/bus/i2c/devices/1-0048/link_status"

# 드라이버 sysfs에서 disconnect 비트마스크 읽기
# bit0=ch0, bit1=ch1, bit2=ch2, bit3=ch3
read_driver_disconnect() {
    local m2="" m1=""
    # 내장 read 로 한 번에 읽는다(4096자까지): 예전의 cat | tr -d '\n' 과 같은 문자열이고 프로세스를 띄우지 않는다.
    { read -r -N 4096 m2 < "$SYSFS_LINK_I2C2"; } 2>/dev/null; m2=${m2//$'\n'/}
    { read -r -N 4096 m1 < "$SYSFS_LINK_I2C1"; } 2>/dev/null; m1=${m1//$'\n'/}
    [ -z "$m2" ] || [ "$m2" -lt 0 ] 2>/dev/null && m2=0
    [ -z "$m1" ] || [ "$m1" -lt 0 ] 2>/dev/null && m1=0
    echo $((m2 | m1))
}

get_cam_disconnect_flag() {
    local v=""
    { read -r -N 4096 v < "$BG_FLAG_FILE"; } 2>/dev/null; v=${v//$'\n'/}
    if [[ ! "$v" =~ ^[0-9]+$ ]]; then
        echo 0
        return 0
    fi
    echo $((v & 0xf))
}

# start_f==0 (시작 마커 미기록) 실패 시점의 관측 사실을 모은다.
#
# 이 경로는 mp4 개수를 세지 않는다. 조건은 gstApp 이 $FILE_ 를 쓰지 않았다는 것뿐인데,
# 마커는 gstApp 이 대표 채널 하나에서만 쓴다(muxSinkBin.cpp). 그래서 대표가 못 뜨면
# 다른 채널이 정상 녹화 중이어도 여기로 떨어진다. 그 구분이 로그에 없으면 "파일이 안
# 생겼다"로 오독된다 — 실제로 파일 2개가 생성된 상태에서 그렇게 읽힌 사례가 있다.
#
# 마커가 비어 세션(분)을 알 수 없으므로 세션에 의존하지 않는 .part 로 채널을 가른다.
#   gstApp 이 여는 이름: <tmp_path>/<vhl>_<YYYYmmdd_HHMMSS>-ch<N>.<muxer>.part
#
# 존재 여부만 보면 안 된다. kill_test 로 gstApp 이 죽으면 .part 가 남고, 정리는
# 안정성 카운트 기반이라 한참 뒤에야 지워진다(CleanupStalePartFiles). 이 로그는
# 실패 후 rst_time(25~35초)에 찍히므로, 그 사이 남아 있는 파일을 "열려 있음"으로
# 세면 멈춘 채널을 녹화 중이라고 말하게 된다 — 이 진단이 설명해야 할 바로 그
# 순간에 거짓말을 하는 셈이다. 기록 중이면 muxer 가 계속 append 하므로 mtime 이
# 갱신된다. 최근 갱신 여부로 가르고, 아니면 stale_part 로 따로 뺀다.
#
# 시계가 뒤로 가면 경과가 음수가 된다. 그때는 판정 근거가 없으므로 stale 로 둔다
# — 확신 없이 "녹화 중"이라고 말하지 않는 쪽이 안전하다.
PART_FRESH_SEC="${PART_FRESH_SEC:-15}"
startup_fail_detail() {
    local n var drv_disc now f mt age en=() disc=() opened=() stale=() nofrag=()
    drv_disc=$(read_driver_disconnect)
    now=$(date +%s)
    for n in 0 1 2 3; do
        [ $(( (drv_disc >> n) & 1 )) -eq 1 ] && disc+=("ch$n")
        var="cam_ch$n"
        [[ "${!var}" == *"$ENABLE_VAL"* ]] || continue
        en+=("ch$n")
        # 같은 채널에 여러 세션의 .part 가 남아 있을 수 있다. 가장 최근 것만 본다.
        f=$(ls -t "${tmp_path}/${vhl_name}"_*-ch${n}.${muxer}.part 2>/dev/null | head -1)
        if [ -z "$f" ]; then
            nofrag+=("ch$n")
            continue
        fi
        mt=$(stat -c %Y "$f" 2>/dev/null)
        if [[ ! "$mt" =~ ^[0-9]+$ ]]; then
            stale+=("ch$n")
            continue
        fi
        age=$((now - mt))
        if [ "$age" -ge 0 ] && [ "$age" -le "$PART_FRESH_SEC" ]; then
            opened+=("ch$n")
        else
            stale+=("ch$n")
        fi
    done
    printf 'en=[%s] disc=[%s] opened=[%s] stale_part=[%s] no_fragment=[%s]' \
        "$(IFS=,; echo "${en[*]}")" \
        "$(IFS=,; echo "${disc[*]}")" \
        "$(IFS=,; echo "${opened[*]}")" \
        "$(IFS=,; echo "${stale[*]}")" \
        "$(IFS=,; echo "${nofrag[*]}")"
}

cam_is_disconnected_unified() {
    local state=$(cam_get_state)
    [ "$state" = "degraded" ] || [ "$state" = "recovering" ]
}

modules_loaded() {
    [ -d "/sys/module/max9296" ] && [ -d "/sys/module/imx8_media_dev" ]
}

# $3 이 1 이면 lifecycle 이 DEGRADED 여도 제출한다. file_check_reboot 가 꺼진 채 DEGRADED 에 머물 때의
# 주기 재시도(maybe_retry_degraded)만 쓴다. 사다리와 끊김 주기 복구의 요청은 지금까지처럼 거부된다.
cam_submit_internal_action() {
    local action=$1 reason=$2 allow_degraded=${3:-0} rc lifecycle
    lifecycle=$(jq -r '.lifecycle // empty' "$PIM_CAMERA_RUN_DIR/owner.json" 2>/dev/null)
    if [ "$lifecycle" != ACTIVE ] && ! { [ "$allow_degraded" = 1 ] && [ "$lifecycle" = DEGRADED ]; }; then
        logger -p local0.warning "[$KEY][$tag:$LINENO] request $action refused: lifecycle=${lifecycle:-unknown} (not ACTIVE): $reason"
        return 69
    fi
    cam_request_submit "$action" monitor "$reason" >/dev/null 2>&1
    rc=$?
    [ "$rc" -eq 0 ] || logger -p local0.err "[$KEY][$tag:$LINENO] request $action submit failed rc=$rc: $reason"
    return "$rc"
}

# 재기동 직후 파일 검사 보류(#190). 앱은 prepare 뒤에야 첫 조각을 열어, 분 경계 마커 기준으로 판정하면
# 아직 만들 수 없던 파일을 누락으로 본다. 이 세션의 첫 조각 신호(먼저 조각을 연 채널이 쓰는 세션 파일)가
# 없고 앱이 init_cooldown_sec 보다 어리면 0(보류)을 돌려준다. 실행기가 앱을 띄우기 직전에 세션 파일을
# 비우므로(cam_start_gstapp) 이전 인스턴스가 쓴 값은 남지 않는다. 앱이 없으면 지금처럼 판정한다(1).
# 보류가 init_cooldown_sec 넘게 이어지면 나이와 무관하게 판정해, 기동 직후 죽는 앱이 반복돼도 사다리가 돈다.
# init_cooldown_sec 는 init 쿨다운 값이지만 여기서는 기동 판정 유예로도 쓴다.
# 앱 나이와 보류 상한은 모두 /proc/uptime(단조 시계)으로 잰다. RTC 설정이 벽시계를 옮겨도 흔들리지 않는다.
FILE_CHECK_HOLD_SINCE=0
CLK_TCK=$(getconf CLK_TCK 2>/dev/null) || CLK_TCK=100
file_check_startup_hold() {
    local start=$1 session app="" proc=${PIM_CAMERA_PROCESS_ROOT:-/proc} p st youngest="" pid="" up age
    session=$(cat "$SESSION_FILE_" 2>/dev/null | tr -d '\n')
    if [ -z "$session" ] && read -r up _ < "$proc/uptime"; then
        up=${up%.*}
        _cam_runtime_app_into app "$PIM_CAMERA_RUNTIME_JSON" 2>/dev/null || app=gstApp
        for p in $(pgrep -x "$app" 2>/dev/null); do
            st=$(cam_process_start_time "$proc/$p/stat") || continue
            if [ -z "$youngest" ] || [ "$st" -gt "$youngest" ]; then youngest=$st; pid=$p; fi
        done
        if [ -n "$youngest" ]; then
            age=$(( up - youngest / CLK_TCK ))
            if [ "$age" -lt "$init_cooldown_sec" ]; then
                [ "$FILE_CHECK_HOLD_SINCE" -gt 0 ] || FILE_CHECK_HOLD_SINCE=$up
                if [ $((up - FILE_CHECK_HOLD_SINCE)) -lt "$init_cooldown_sec" ]; then
                    logger -p local0.notice "[$KEY][$tag:$LINENO] skip file check: $app pid=$pid age=${age}s < ${init_cooldown_sec}s, no fragment yet for start_video_time_:$start (held $((up - FILE_CHECK_HOLD_SINCE))s)"
                    return 0
                fi
            fi
        fi
    fi
    FILE_CHECK_HOLD_SINCE=0
    return 1
}

# 파일검사 사다리 단계를 셈한 직후 부른다(#223). gstApp 이 기동 중 MAX9296 prepare 실패로 CSI 하나를
# 끄고 떴다면(PARTIAL) 그 CSI 는 gstapp_restart 로 돌아오지 않는다 - 같은 전원 epoch 에서는 다시 cold init
# 할 수 없고, 정상 CSI 의 전원 참조가 앱 재시작을 넘어 남아 epoch 가 넘어가지 않는다(gstApp#148, .6 에서
# 3회 모두 errno=-116). 그런 실행이면 retry_total 을 module_reload 단계 하한(3)으로 올린다.
# 판정은 지금 떠 있는 앱 pid 가 쓴 health 스냅샷의 reason_detail 접두로만 한다. code 는 #222 에서 바뀔 수 있다.
# 이번에 빠진 채널과 겹칠 때만, gstapp_restart 구간(≤2)에서만 올리므로 module_reload·reboot 상한은 그대로다.
# 스냅샷·jq·앱이 없거나, schema 가 1 이 아니거나, pid 가 다르면 손대지 않는다. health 계약의 예외 하나로
# 적어 두었다(docs/camera-health/health-contract-v1.md §6). $@=이번 검사에서 빠진 채널(ch0..ch3)
file_check_partial_floor() {
    local snapshot="${PIM_CAMERA_RUN_DIR:-/run/pim-camera}/gstApp.json" app="" fields snap_pid off ch m hit=()
    [ "$retry_total" -le 2 ] || return 1
    [ -r "$snapshot" ] || return 1
    fields=$(jq -r 'select(.schema == 1) | [(.pid // "" | tostring)] + [.observations[]? | select(.block == "gstreamer" and ((.reason_detail // "") | startswith("MAX9296 prepare failed"))) | .scope.id // empty] | join(" ")' "$snapshot" 2>/dev/null) || return 1
    read -r snap_pid off <<<"$fields"
    [[ "$snap_pid" =~ ^[0-9]+$ ]] || return 1
    _cam_runtime_app_into app "$PIM_CAMERA_RUNTIME_JSON" 2>/dev/null || app=gstApp
    pgrep -x "$app" 2>/dev/null | grep -qx "$snap_pid" || return 1
    for ch in $off; do
        for m in "$@"; do [ "$ch" = "$m" ] && hit+=("$ch"); done
    done
    [ "${#hit[@]}" -gt 0 ] || return 1
    retry=$((3 - retry_boot))
    retry_total=3
    logger -p local0.error "[$KEY][$tag:$LINENO] skip gstapp_restart: $app pid=$snap_pid started with $(IFS=,; echo "${hit[*]}") off by MAX9296 prepare failure, which only module_reload clears (retry=$retry boot=$retry_boot total=$retry_total)"
    return 0
}

# 사다리가 복구를 요청하기 직전에, 드라이버가 보는 채널별 ISP 프레임 카운터(HINF)가 움직이는지를 남긴다(#192).
# 파일 검사 실패 로그는 파일이 빠진 채널만 알려 준다. ISP 하나가 멈추면 같은 CSI 의 두 채널이 함께 빠지므로
# 어느 ISP 가 멈췄는지, ISP 쪽 문제인지(카운터 정지) 그 뒤 단계의 문제인지(카운터 진행)는 복구가 끝나면 알 수 없다.
# 드라이버의 health_raw 를 ISP_EVIDENCE_GAP_SEC 간격으로 두 번 읽어 hinf_count 를 견준다. 드라이버가 주는
# hinf_progress 는 모든 독자가 함께 쓰는 직전 읽기와 견준 값이라 쓰지 않는다. health_raw 읽기는 잠금을 기다리지
# 않고 레지스터를 쓰지 않는다(max9296 docs/health-raw-v1.md). 기록 전용이다 - 판정과 요청은 바꾸지 않고, 읽지
# 못해도 사다리는 그대로 간다. 채널 표기: ok(전>후) 진행, STALL(전>후) 정지, off 끈 채널, link-down, isp-<상태>
# (카운터를 못 읽음). 장치 단위: unreadable, schema?, busy(드라이버가 다른 일을 하는 중). $1=요청 사유
SYSFS_HEALTH_I2C2="/sys/bus/i2c/devices/2-0048/health_raw"
SYSFS_HEALTH_I2C1="/sys/bus/i2c/devices/1-0048/health_raw"
ISP_EVIDENCE_GAP_SEC=1
ISP_EVIDENCE_FILTER='
def parse($s): try ($s | fromjson) catch null;
def dev($p; $q):
  if ($p | type) != "object" or ($q | type) != "object" then "unreadable"
  elif $p.schema != 1 or $q.schema != 1 then "schema?"
  elif $p.busy == true or $q.busy == true then "busy"
  else
    ([ $q.channels[]? as $c
       | ([ $p.channels[]? | select(.channel == $c.channel) ] | first) as $o
       | "ch\($c.channel)=" + (
           if $c.enabled != true then "off"
           elif $c.link.up != true then "link-down"
           elif ($c.isp.hinf_count | type) != "number" or ($o.isp.hinf_count | type) != "number" then "isp-\($c.isp.status // "unknown")"
           elif $c.isp.hinf_count == $o.isp.hinf_count then "STALL(\($o.isp.hinf_count)>\($c.isp.hinf_count))"
           else "ok(\($o.isp.hinf_count)>\($c.isp.hinf_count))" end)
     ] | join(" ")) as $chs
    | (if $chs == "" then "no-channels" else $chs end) + (if $q.streaming != true then " not-streaming" else "" end)
  end;
[ dev(parse($a1); parse($a2)), dev(parse($b1); parse($b2)) ] | join(" | ")'
ladder_isp_evidence_log() {
    local a1 b1 a2="" b2="" out=""
    a1=$(timeout 2 cat "$SYSFS_HEALTH_I2C2" 2>/dev/null)
    b1=$(timeout 2 cat "$SYSFS_HEALTH_I2C1" 2>/dev/null)
    if [ -n "$a1" ] || [ -n "$b1" ]; then
        sleep "$ISP_EVIDENCE_GAP_SEC"
        a2=$(timeout 2 cat "$SYSFS_HEALTH_I2C2" 2>/dev/null)
        b2=$(timeout 2 cat "$SYSFS_HEALTH_I2C1" 2>/dev/null)
        out=$(jq -rn --arg a1 "$a1" --arg a2 "$a2" --arg b1 "$b1" --arg b2 "$b2" "$ISP_EVIDENCE_FILTER" 2>/dev/null) || out=""
    fi
    logger -p local0.error "[$KEY][$tag:$LINENO] isp evidence before $1 request: ${out:-unavailable}"
    return 0
}

# 런타임 앱 프로세스가 없으면 0. file_check_startup_hold 와 같은 앱 이름 해석을 쓰되 전역 app 은 덮지 않는다.
cam_app_absent() {
    local runtime_app rc=0
    _cam_runtime_app_into runtime_app "$PIM_CAMERA_RUNTIME_JSON" 2>/dev/null || runtime_app=gstApp
    pgrep -x "$runtime_app" >/dev/null 2>&1 || rc=$?
    # pgrep 이 프로세스를 읽지 못하면(rc 2·3) 없다고 단정하지 않는다. episode 를 보존하지 않고 지금처럼 판정한다.
    [ "$rc" -eq 1 ]
}

# 끊김 episode 가 열려 있으면 0(#213). 상태 파일은 끊김 처리 중에만 남는데, 앱이 죽은 채라면
# 플래그가 0 으로 내려가도 연결이 회복된 것이 아니라 끊김이 이어진 것으로 본다.
# 재지 않은 0 으로 보존 중인(kept) 이력은 열린 것으로 보지 않는다(#216). 예전에는 이 창에서 이력이 지워졌으므로
# 시작 마커 경로가 지금처럼 일반 사다리를 타야 한다 — 끊김 분기로 가면 재기동마다 module_reload 가 끝없이 돈다.
disconnect_episode_open() {
    local state=""
    [ -f "$DISCONNECT_INIT_CAM_STATE_FILE" ] || return 1
    { read -r state < "$DISCONNECT_INIT_CAM_STATE_FILE"; } 2>/dev/null
    case "$state" in *,kept*) return 1 ;; esac
    cam_app_absent
}

# 앱이 없는 동안 보존한 episode 에 보류 표시를 붙인다. 그동안은 측정이 없으므로 다시 측정되는
# 첫 표본에서 grace 를 새로 연다(#213 A-R1-001). 읽는 쪽은 awk 로 첫 두 필드만 본다.
# 표시(held·kept)는 붙은 순서와 관계없이 있는지만 본다(#216).
mark_disconnect_episode_held() {
    local state
    state=$(cat "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null) || return 0
    case "$state" in *,held*) return 0 ;; esac
    printf "%s,held" "$state" > "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null
}

# BG 가 재지 않은 플래그 0 으로 보존한 이력에 보존 표시를 붙인다(#216). first_seen·last_init 은 그대로 두고,
# 다음 측정 표본이 이력을 다시 쓰면 표시는 사라진다.
mark_disconnect_episode_kept() {
    local state
    state=$(cat "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null) || return 0
    case "$state" in *,kept*) return 0 ;; esac
    printf "%s,kept" "$state" > "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null
}

# 시작 마커 부재 경로의 판정. 0 이면 끊김 분기, 1 이면 일반 사다리(#213).
start_marker_disconnect_path() {
    (( $1 != 0 )) || disconnect_episode_open
}

# BG 가 이번 플래그를 쓸 때 카메라 링크를 재지 않았으면 0(#216). 이유는 CAM_LINK_UNMEASURED_WHY 에 남긴다.
# BG 는 des 가 아직 프로그램되지 않은 버스(link_status -1)를 빼고 재므로(drv_ready_mask), 활성 버스가 전부 -1 이면
# 연결 검사를 통째로 건너뛴다. 한 버스만 -1 이면 나머지 버스는 쟀다 — 설정만 켜고 스트리밍하지 않는 버스는
# 영영 -1 이라(BG 의 미초기화 로그 억제 주석) 그것까지 재지 않음으로 보면 이력이 끝내 지워지지 않는다.
# 녹화 구성에서는 시작 마커와 앱이 함께 있을 때만 잰다(gstapp_playing). module_reload 직후에는 vcm 이 이전
# 시작 시각으로 마커를 먼저 쓸 수 있어(.6 camera17, 조각 없이 마커 생김) -1 검사를 마커보다 먼저 한다.
# 녹화 없는 capture 구성은 마커가 생기지 않으므로 메인 루프의 녹화 비활성 조건과 같은 술어로 마커·앱을 보지 않는다.
# 빈 마커는 파일 검사가 비운 재생 중 상태라 BG 처럼 존재만 본다. csi1 은 ch0/ch1(i2c2), csi2 는 ch2/ch3(i2c1)이다.
# 한계: BG 가 플래그를 쓴 때가 아니라 chk 가 읽는 지금의 상태로 판정한다. 마커가 막 생긴 뒤 BG 가 다음 플래그를
# 쓰기 전의 표본은 묵은 0 을 잰 값으로 볼 수 있다. 실제 끊김은 STREAMON 뒤 drv≠0 이라 이 분기에 오지 않고,
# 드라이버는 정상인데 chk_cam_connect 만 잡는 결함에서만 예전처럼 지워진다(#216 Tribunal A-R1-001).
cam_link_unmeasured() {
    local raw2="" raw1="" buses=0 uninit=0
    CAM_LINK_UNMEASURED_WHY=""
    if [ "$csi1_en" = 1 ]; then
        buses=$((buses + 1)); { read -r raw2 < "$SYSFS_LINK_I2C2"; } 2>/dev/null
        [ "$raw2" != "-1" ] || uninit=$((uninit + 1))
    fi
    if [ "$csi2_en" = 1 ]; then
        buses=$((buses + 1)); { read -r raw1 < "$SYSFS_LINK_I2C1"; } 2>/dev/null
        [ "$raw1" != "-1" ] || uninit=$((uninit + 1))
    fi
    if (( buses > 0 && uninit == buses )); then
        CAM_LINK_UNMEASURED_WHY="link_status i2c2=${raw2:-na} i2c1=${raw1:-na}"
        return 0
    fi
    [[ "$cap_en" == *"$ENABLE_VAL"* && "$cap_record_en" != *"$ENABLE_VAL"* ]] && return 1
    if [ ! -f "$FILE_" ]; then
        CAM_LINK_UNMEASURED_WHY="no start marker"
        return 0
    fi
    cam_app_absent || return 1
    CAM_LINK_UNMEASURED_WHY="app absent"
    return 0
}

maybe_init_cam_on_disconnect() {
    local cam_disconnect_flag now first_seen last_init
    local kept_logged=${DISCONNECT_UNMEASURED_LOGGED:-0}
    DISCONNECT_UNMEASURED_LOGGED=0

    cam_disconnect_flag=$(get_cam_disconnect_flag)
    local drv_disc
    drv_disc=$(read_driver_disconnect)
    if (( cam_disconnect_flag == 0 )) && (( drv_disc == 0 )); then
        # 앱이 죽은 채 열려 있는 episode 는 플래그가 내려가도 이력을 지우지 않는다.
        if disconnect_episode_open; then
            mark_disconnect_episode_held
            return 1
        fi
        # BG 가 링크를 재지 않고 쓴 플래그 0 은 회복이 아니다(#216). 이력과 재부팅 플래그를 그대로 둔다.
        # 조치 직후의 짧은 창이라 보류 표시는 붙이지 않는다 — first_seen 을 다시 열면 180초 간격은 지켜도
        # DISCONNECT_MAX_SEC 가 쌓이지 않는다. 대신 보존 표시를 붙여 episode 를 열린 것으로 보지 않게 한다.
        # 지울 것이 없으면 판정하지 않는다(평상시에는 파일 검사 두 번뿐).
        if { [ -f "$DISCONNECT_INIT_CAM_STATE_FILE" ] || [ -f "$DISCONNECT_REBOOT_FLAG" ]; } &&
           cam_link_unmeasured; then
            if [ -f "$DISCONNECT_INIT_CAM_STATE_FILE" ]; then
                mark_disconnect_episode_kept
                # 보존 중에도 앱이 없으면 #213 처럼 보류를 붙여 측정 없는 부재 시간을 grace·max_sec 에서 뺀다.
                # 시작 마커 경로는 kept 이력을 열린 episode 로 보지 않으므로 그대로 일반 사다리를 탄다.
                ! cam_app_absent || mark_disconnect_episode_held
                (( kept_logged )) ||
                    logger -p local0.notice "[$KEY][$tag:$LINENO] disconnect state kept: BG did not measure link ($CAM_LINK_UNMEASURED_WHY)"
                DISCONNECT_UNMEASURED_LOGGED=1
            fi
            return 1
        fi
        if [ -f "$DISCONNECT_INIT_CAM_STATE_FILE" ]; then
            logger -p local0.notice "[$KEY][$tag:$LINENO] disconnect state cleared (flag=$cam_disconnect_flag drv=$drv_disc)"
        fi
        # 평상시에는 지울 것이 없다 — 파일이 있을 때만 rm 을 띄운다.
        if [ -e "$DISCONNECT_INIT_CAM_STATE_FILE" ] || [ -L "$DISCONNECT_INIT_CAM_STATE_FILE" ]; then
            rm -f "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null
        fi
        # 연결이 회복됐으므로 다음 episode 를 위해 에스컬레이션 이력도 지운다.
        if [ -e "$DISCONNECT_REBOOT_FLAG" ] || [ -L "$DISCONNECT_REBOOT_FLAG" ]; then
            rm -f "$DISCONNECT_REBOOT_FLAG" 2>/dev/null
        fi
        return 1
    fi

    now=$(date +%s)
    first_seen=$(cat "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null | awk -F',' '{print $1}')
    last_init=$(cat "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null | awk -F',' '{print $2}')
    if [[ ! "$first_seen" =~ ^[0-9]+$ ]]; then
        first_seen=$now
    fi
    if [[ ! "$last_init" =~ ^[0-9]+$ ]]; then
        last_init=0
    fi
    # 보류됐던 episode 는 측정이 없던 앱 부재 시간을 grace·max_sec 에 넣지 않는다(#213 A-R1-001).
    case "$(cat "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null)" in *,held*) first_seen=$now ;; esac

    if (( (now - first_seen) < DISCONNECT_INIT_CAM_GRACE_SEC )); then
        printf "%s,%s" "$first_seen" "$last_init" > "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null
        return 1
    fi

    # disconnect 지속시간이 상한을 넘으면 리부팅 1회로 에스컬레이션한다.
    # 이 경로는 retry/retry_boot 를 증가시키지 않아 원래 상한이 없다.
    # DISCONNECT_MAX_SEC=0 이면 비활성(기본) — 기존 동작을 그대로 유지한다.
    local max_sec="${DISCONNECT_MAX_SEC:-0}"
    [[ "$max_sec" =~ ^[0-9]+$ ]] || max_sec=0
    if (( max_sec > 0 )) && (( (now - first_seen) >= max_sec )); then
        if [ -f "$DISCONNECT_REBOOT_FLAG" ]; then
            logger -p local0.notice "[$KEY][$tag:$LINENO] disconnect persisted $((now - first_seen))s, already escalated once - keep periodic init_cam"
        elif [[ "$file_chk_reboot" == *"$ENABLE_VAL"* ]]; then
            # 플래그를 영구 경로에 남기지 못하면(디스크 풀·퍼미션 등) 재부팅 후 이력이
            # 사라져 리부팅 루프가 된다. 쓰기를 확인하고, 실패하면 리부팅하지 않는다.
            if mkdir -p "$DISCONNECT_REBOOT_FLAG_DIR" 2>/dev/null &&
               printf "%s" "$now" > "$DISCONNECT_REBOOT_FLAG" 2>/dev/null &&
               [ -s "$DISCONNECT_REBOOT_FLAG" ]; then
                logger -p local0.emerg "[$KEY][$tag:$LINENO] rebooting because cam disconnect persisted $((now - first_seen))s (flag=$cam_disconnect_flag max=${max_sec}s)"
                sync
                sleep 1
                if ! cam_submit_internal_action reboot_fallback "disconnect persisted $((now - first_seen))s"; then
                    rm -f "$DISCONNECT_REBOOT_FLAG" 2>/dev/null
                    logger -p local0.err "[$KEY][$tag:$LINENO] reboot fallback request was not accepted; retry remains enabled"
                fi
                return 0
            fi
            logger -p local0.err "[$KEY][$tag:$LINENO] cannot persist reboot flag ($DISCONNECT_REBOOT_FLAG) - skip escalation reboot"
        else
            logger -p local0.notice "[$KEY][$tag:$LINENO] disconnect persisted $((now - first_seen))s but file_check_reboot is not true - keep periodic init_cam"
        fi
    fi

    if (( (now - last_init) >= DISCONNECT_INIT_CAM_INTERVAL_SEC )); then
        logger -p local0.notice "[$KEY][$tag:$LINENO] cam disconnect($cam_disconnect_flag): periodic init_cam.sh (interval=${DISCONNECT_INIT_CAM_INTERVAL_SEC}s)"
        printf "%s,%s" "$first_seen" "$now" > "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null
        cam_submit_internal_action module_reload "disconnect periodic recovery"
        return 0
    fi

    printf "%s,%s" "$first_seen" "$last_init" > "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null
    return 1
}

# file_check_reboot 가 꺼진 채 복구 실패로 DEGRADED 에 머물 때의 주기 재시도 (#192).
# 꺼진 설정에서 데몬이 낸 복구가 실패하면 실행기는 재부팅으로 넘어가지 않고 owner 를 DEGRADED 로 둔다
# (cam_operate_control.sh 의 _coc_reboot_escalation_blocked). DEGRADED 에서는 사다리와 끊김 주기 복구의
# 요청이 모두 거부되고 liveness 도 돌지 않으므로, 그대로 두면 녹화가 멈춘 채 남는다(.6 2026-11-24 실측).
# 끊김 주기 복구와 같은 간격마다 camera_hard_reset 을 한 번 낸다. 성공하면 실행기가 ACTIVE 로 되돌리고,
# 실패하면 다시 DEGRADED 가 되어, 그 실패를 본 때부터 간격을 다시 잰 뒤 또 낸다. 하드 리셋은 모듈 재적재나
# 하드 리셋이 실패한 뒤(dirty) apply-config 와 기동이 고르는 단계와 같다(_coc_effective_steps).
# gstapp_restart 실패 뒤에도 같은 단계를 낸다 — 가벼운 단계가 이미 실패한 자리다.
# 대상은 마지막 요청이 실패한 복구 요청(gstapp_restart, module_reload, camera_hard_reset)일 때뿐이다.
# apply-config 실패, 정지 요청, 설정 오류, 소비자 기동 실패로 생긴 DEGRADED 는 건드리지 않는다. 판정은
# 상태·이력 파일의 형식을 아는 실행기 쪽 cam_degraded_by_failed_recovery 가 한다. 재부팅이 켜진 설정에서는
# 아무것도 하지 않는다. lifecycle 은 cam_monitor_control_iteration 이 반복마다 내놓은 값이라 평소에는 jq 를
# 띄우지 않고, 상태와 이력은 간격이 찬 반복에서만 읽는다.
degraded_since=0
maybe_retry_degraded() {
    local up iv
    if [ "${PIM_CAMERA_MONITOR_LIFECYCLE:-}" != DEGRADED ] || [ "${PIM_CAMERA_AUTO_REBOOT:-1}" != 0 ]; then
        degraded_since=0
        return 1
    fi
    _final_watch_uptime_into up || return 1
    # 처음 본 반복은 시각만 적는다(경과 0 이라 아래에서 걸러진다).
    [ "$degraded_since" -ne 0 ] || degraded_since=$up
    ladder_retry_interval_into iv
    [ $((up - degraded_since)) -ge "$iv" ] || return 1
    degraded_since=$up
    if ! cam_degraded_by_failed_recovery; then
        logger -p local0.notice "[$KEY][$tag:$LINENO] DEGRADED retry skipped: not a failed recovery request (${CAM_DEGRADED_CAUSE:-unknown})"
        return 1
    fi
    logger -p local0.error "[$KEY][$tag:$LINENO] DEGRADED for ${iv}s with file_check_reboot off after a failed recovery (${CAM_DEGRADED_CAUSE}): request camera_hard_reset"
    # 접수됐으면 시계를 지운다. 요청은 다음 반복에서 실행되고, 실패하면 그 뒤 DEGRADED 를 처음 본 때부터
    # 간격을 다시 잰다(제출 시각부터 재면 실행 시간만큼 쉬는 시간이 줄어든다). 접수되지 않았으면 한 간격 뒤다.
    if cam_submit_internal_action camera_hard_reset "degraded periodic recovery" 1; then
        degraded_since=0
        return 0
    fi
    return 1
}

# $1이 10진 정수가 아니면(jq 실패로 빈 문자열 등) $2를 돌려준다.
_cfg_num() {
    if [[ "$1" =~ ^[0-9]+$ ]]; then printf '%s' "$1"; else printf '%s' "$2"; fi
}

GetConfig_() {
    IFS=$'\t' read -r \
        srt_en file_chk_reboot time_rec_en file_check_delay \
        startup_grace_extra_sec camera_startup_grace_sec init_cooldown_sec \
        DISCONNECT_INIT_CAM_INTERVAL_SEC DISCONNECT_INIT_CAM_GRACE_SEC \
        DISCONNECT_MAX_SEC < <(
        jq -r '[
            (.VCM.srt_enable // false),
            (.ETC.file_check_reboot // false),
            (.VCM.file_time_check // false),
            (.ETC.file_check_delay // 10),
            (.ETC.startup_grace_extra_sec // 10),
            (.ETC.camera_startup_grace_sec as $v
             | if ($v | type) == "number" then
                   if ($v >= 0) and (($v | floor) == $v) then $v else 25 end
               else 25 end),
            (.ETC.init_cooldown_sec // 40),
            (.ETC.disconnect_init_interval_sec // 180),
            (.ETC.disconnect_init_grace_sec // 60),
            (.ETC.disconnect_max_sec // 0)
        ] | @tsv' "$FILE_JSON_"
    )
    unset IFS

    # jq 실패(설정 파일 없음/손상) 시 read 는 모든 변수를 빈 문자열로 채운다.
    # 빈 값은 (( )) 산술에서 0으로 취급되어 grace/cooldown 보호가 조용히 사라지므로
    # 반드시 선언된 기본값으로 되돌린다.
    file_check_delay=$(_cfg_num "$file_check_delay" "$FILE_CHECK_DELAY_DEFAULT")
    startup_grace_extra_sec=$(_cfg_num "$startup_grace_extra_sec" "$STARTUP_GRACE_EXTRA_SEC_DEFAULT")
    camera_startup_grace_sec=$(_cfg_num "$camera_startup_grace_sec" "$CAMERA_STARTUP_GRACE_SEC_DEFAULT")
    init_cooldown_sec=$(_cfg_num "$init_cooldown_sec" "$INIT_COOLDOWN_SEC_DEFAULT")
    DISCONNECT_INIT_CAM_INTERVAL_SEC=$(_cfg_num "$DISCONNECT_INIT_CAM_INTERVAL_SEC" "$DISCONNECT_INIT_CAM_INTERVAL_SEC_DEFAULT")
    DISCONNECT_INIT_CAM_GRACE_SEC=$(_cfg_num "$DISCONNECT_INIT_CAM_GRACE_SEC" "$DISCONNECT_INIT_CAM_GRACE_SEC_DEFAULT")
    DISCONNECT_MAX_SEC=$(_cfg_num "$DISCONNECT_MAX_SEC" "$DISCONNECT_MAX_SEC_DEFAULT")
    # 불리언(srt_en, file_chk_reboot, time_rec_en)은 빈 값이면 비활성으로 판정되어
    # 이미 안전측이므로 건드리지 않는다.
    # 실행기가 본다(cam_operate_control.sh 의 _coc_reboot_escalation_blocked). file_check_reboot 가 꺼져
    # 있으면 데몬이 스스로 낸 복구 요청은 실패해도 재부팅으로 올라가지 않는다. 사다리의 재부팅 단계와 같은
    # 술어로 만들고, apply-config 의 policy_reload 가 이 함수를 다시 부르므로 여기서 세운다.
    # shellcheck disable=SC2034  # 같은 셸에서 도는 실행기가 읽는다
    if [[ "$file_chk_reboot" == *"${ENABLE_VAL:-true}"* ]]; then PIM_CAMERA_AUTO_REBOOT=1; else PIM_CAMERA_AUTO_REBOOT=0; fi

    #read  srt_en file_chk_reboot time_rec_en file_check_delay < <(jq -r '[.VCM.srt_enable, .ETC.file_check_reboot, .VCM.file_time_check, .ETC.file_check_delay] | @tsv' $FILE_JSON_)
}

GetConfig() {
    IFS=$'\t' read -r \
        app vhl_name rec_min cap_en cap_record_en cap_rtsp_en \
        tmp_path sd_tmp_path final_path muxer cam_ch0 cam_ch1 cam_ch2 cam_ch3 < <(
        jq -r '[
            (.VHL_CAM.app // "streamApp"),
            (.VHL_CAM.vhl_name // "VD3001"),
            (.VHL_CAM.recording_time // 1),
            (.VHL_CAM.capture.enable // false),
            (.VHL_CAM.capture.record // false),
            (.VHL_CAM.capture.rtsp   // false),
            (.VHL_CAM.tmp_path // "/mnt/sd_cam/tmp"),
            (.VHL_CAM.sd_tmp_path // .VHL_CAM.tmp_path // "/mnt/sd_cam/tmp"),
            (.VHL_CAM.final_path // "/mnt/sd_cam"),
            (.VHL_CAM.muxer // "mp4"),
            (.VHL_CAM.i2c2.ch0.enable // false),
            (.VHL_CAM.i2c2.ch1.enable // false),
            (.VHL_CAM.i2c1.ch2.enable // false),
            (.VHL_CAM.i2c1.ch3.enable // false)
        ] | @tsv' "$FILE_JSON"
    )
    unset IFS

    # Preserve config paths (used for SD retention even if runtime overrides apply)
    final_path_cfg="$final_path"
    sd_tmp_path_cfg="$sd_tmp_path"

    rec_time=$((rec_min*60))
    #rst_time=$((rec_time+90))
    #rst_time=20
    if [[ "$cam_ch0" == *"$ENABLE_VAL"* ]] || [[ "$cam_ch1" == *"$ENABLE_VAL"* ]]; then
        #logger -p local0.notice "[$key][$tag:$LINENO] csi1 enable"
        csi1_en=1
    fi

    if [[ "$cam_ch2" == *"$ENABLE_VAL"* ]] || [[ "$cam_ch3" == *"$ENABLE_VAL"* ]]; then
        #logger -p local0.notice "[$key][$tag:$LINENO] csi2 enable"
        csi2_en=1
    fi

    if [[ "$csi1_en" -eq 1 ]] && [[ "$csi2_en" -eq 1 ]]; then
        rst_time=35
    else
        rst_time=25
    fi
    # PLAYING transition delay is independent of the number of CSI domains.
    # Cold-start protection of the file check is file_check_startup_hold (#190).
    # camera_startup_grace_sec is only logged here; pim_guardian applies it (#214).
    app_delay=$CAM_APP_PLAY_DELAY_SEC_DEFAULT
}

StartScript() {
pid=$(ps -ef |grep $1 |grep -v grep |awk '{print $2}')
if [ ! -n "$pid" ]; then
    #echo "no" >/dev/null
    logger -p local0.notice "[$KEY][$tag:$LINENO] $service start"
    /opt/pim/bin/$1 &
fi
}

# .part 파일을 2단계로 이동하는 함수 (경로 동일 케이스 대응)
MovePartFile() {
    local part_file="$1"
    local filename=$(basename "$part_file")
    local final_name
    # .part 확장자가 있으면 제거, 없으면 그대로 유지
    if [[ "$filename" == *.part ]]; then
        final_name="${filename%.part}"
    else
        final_name="$filename"
    fi

    # P1-A: SD 상태가 60s 사이클 사이에 바뀔 수 있으므로 commit 시점에 모드를 재확인하여
    # final_path / sd_tmp_path 가 현재 SD 상태에 맞도록 보장한다.
    # (SD가 마운트 해제됐는데도 final_path가 SD인 채로 mv 시도하면 rootfs 마운트포인트에
    # 잘못 쓰이고 heartbeat가 거짓으로 갱신될 수 있다.)
    apply_storage_mode_overrides

    local src_file="$part_file"
    local part_dir
    part_dir=$(dirname "$part_file")
    local tmp_dir="${tmp_path%/}"
    local sd_tmp_dir="${sd_tmp_path%/}"
    local final_dir="${final_path%/}"

    # Treat a symlink, empty file, or missing fragment as unpublishable.
    # These conditions still do not prove that the recorder write FD is closed.
    if [ ! -f "$part_file" ] || [ -L "$part_file" ] || [ ! -s "$part_file" ]; then
        logger -p local0.warning "[$KEY][$tag:$LINENO] invalid source fragment: $part_file"
        return 1
    fi

    local final_dest="${final_dir}/${final_name}"
    local publish_tool="${FINALIZER_NOREPLACE_TOOL:-/opt/pim/bin/finalizer_noreplace}"
    if [ ! -x "$publish_tool" ] || [ -L "$publish_tool" ]; then
        logger -p local0.error "[$KEY][$tag:$LINENO] no verified executable no-replace publisher: $publish_tool"
        return 1
    fi
    # Early collision guard avoids a redundant RAM-to-SD copy. It is not the
    # concurrency guarantee: renameat2(RENAME_NOREPLACE) enforces that.
    if [ "$part_file" != "$final_dest" ] \
       && { [ -e "$final_dest" ] || [ -L "$final_dest" ]; }; then
        logger -p local0.warning "[$KEY][$tag:$LINENO] final destination already exists: $final_name"
        return 1
    fi

    logger -p local0.debug "[$KEY][$tag:$LINENO] processing: $filename"

    # Stage 1: tmp_path → sd_tmp_path
    # - Only run when the input file is actually in tmp_path
    # - This avoids "cp to self" when recovering a stale .part already in sd_tmp_path
    if [ "$tmp_dir" != "$sd_tmp_dir" ] && [ "$part_dir" = "$tmp_dir" ]; then
        # Stage 1 can cross filesystems, so prepare a private staged copy
        # and atomically claim the intended sd_tmp basename with ln(2).
        # Existing staged files are never replaced, including under races.
        local staged_path="${sd_tmp_dir}/${filename}"
        local stage_dir stage_tmp
        # mktemp creates regular files as 0600. Copying into such a file
        # leaves a finalized ext4 recording unreadable by non-root users.
        # Instead create a private directory and let cp create a NEW file.
        stage_dir=$(mktemp -d "${sd_tmp_dir}/.finalizer-stage1.XXXXXXXX") || {
            logger -p local0.error "[$KEY][$tag:$LINENO] Stage1 cannot create private directory: $filename"
            return 1
        }
        stage_tmp="$stage_dir/$filename"
        # The scoped umask preserves a recorder's ordinary 0644/0640/0600
        # file permissions without requiring FAT32/exFAT chmod/chown support.
        if ! (umask 022; cp --preserve=timestamps -- "$part_file" "$stage_tmp"); then
            command rm -f -- "$stage_tmp"
            rmdir -- "$stage_dir" 2>/dev/null || true
            logger -p local0.error "[$KEY][$tag:$LINENO] Stage1 cp failed: $filename"
            return 1
        fi
        if ! sync -f "$stage_tmp" 2>/dev/null; then
            # Neither file-scoped nor global sync succeeded; a staged copy
            # cannot replace the sole RAM recording on this evidence.
            command rm -f -- "$stage_tmp"
            rmdir -- "$stage_dir" 2>/dev/null || true
            logger -p local0.error "[$KEY][$tag:$LINENO] Stage1 data sync failed: $filename"
            return 1
        fi

        if ! "$publish_tool" "$stage_tmp" "$staged_path"; then
            # Atomic RENAME_NOREPLACE either moves the temporary directory
            # entry or leaves both entries unchanged.
            command rm -f -- "$stage_tmp"
            rmdir -- "$stage_dir" 2>/dev/null || true
            logger -p local0.warning "[$KEY][$tag:$LINENO] Stage1 staged collision or unsupported no-replace rename: $filename"
            return 1
        fi
        # Successful rename consumed the temp filename; its private directory
        # is now empty and may be removed without touching any recording.
        if ! rmdir -- "$stage_dir"; then
            logger -p local0.error "[$KEY][$tag:$LINENO] Stage1 private directory cleanup failed: $filename"
            return 1
        fi
        if ! sync -f "$sd_tmp_dir" 2>/dev/null; then
            # Keep both RAM original and staged copy for manual reconciliation.
            logger -p local0.error "[$KEY][$tag:$LINENO] Stage1 directory sync failed: $filename"
            return 1
        fi
        # Release the RAM source only after a complete, non-overwriting copy
        # exists. A failed unlink leaves both paths for controlled recovery.
        if ! rm -- "$part_file"; then
            logger -p local0.error "[$KEY][$tag:$LINENO] Stage1 RAM source unlink failed: $filename"
            return 1
        fi
        logger -p local0.debug "[$KEY][$tag:$LINENO] Stage1: $filename -> sd_tmp"
        src_file="$staged_path"
    fi

    # Stage 2: sd_tmp_path → final_path (.part 확장자 있으면 제거)
    if [ "$src_file" = "$final_dest" ]; then
        logger -p local0.debug "[$KEY][$tag:$LINENO] Stage2 skip (same path): $final_name"
    elif ! "$publish_tool" "$src_file" "$final_dest"; then
        # renameat2(RENAME_NOREPLACE) atomically moves a file without
        # overwriting an existing destination. It works on verified support
        # for FAT/vfat/ext4/exFAT without relying on POSIX hardlinks.
        # For unsupported filesystems or EXDEV, fail closed; keep source.
        logger -p local0.error "[$KEY][$tag:$LINENO] Stage2 collision or unsupported no-replace rename: $filename"
        return 1
    else
        # The staged source pathname is already gone after successful rename.
        # On a crash, destination either exists completely or does not exist.
        if ! sync -f "$final_dest" 2>/dev/null; then
            # Atomic rename may have occurred, but durability is unverified;
            # do not advance heartbeat or consume the session marker.
            logger -p local0.error "[$KEY][$tag:$LINENO] Stage2 final file sync failed: $filename"
            return 1
        fi
        if ! sync -f "$final_dir" 2>/dev/null; then
            logger -p local0.error "[$KEY][$tag:$LINENO] Stage2 final directory sync failed: $filename"
            return 1
        fi
    fi

    # P2-3: final arrival heartbeat. The rename preserves source mtime.
    # fragment 생성 시점을 본다. 정확한 "최근 final 도착 시각"을 별도 파일로 기록한다.
    date +%s > "$FINAL_HEARTBEAT_FILE" 2>/dev/null

    logger -p local0.info "[$KEY][$tag:$LINENO] Complete: $final_name"
    return 0
}

is_sd_ok() {
    [ -f "$SD_MOUNT_FLAG_FILE" ] && grep -qE '^(1|2)$' "$SD_MOUNT_FLAG_FILE"
}

is_ram_only_mode() {
    # RAM cap retention must run ONLY in RAM-only mode.
    # Enter RAM-only mode when SD is not OK or SD writes are force-disabled.
    local disable_file="${SD_WRITE_DISABLE_FILE:-$SD_WRITE_DISABLE_FILE_DEFAULT}"
    if ! is_sd_ok; then
        return 0
    fi
    if [ -f "$disable_file" ]; then
        return 0
    fi
    return 1
}

extract_session_id_from_filename() {
    # Expected patterns:
    # - <name>_YYYYMMDD_HHMMSS-chX.mp4(.part)
    # - <name>_YYYYMMDD_HHMMSS-chX.ts(.part)
    # Return: YYYYMMDD_HHMM
    local base="$1"
    # Accept both aligned (SS=00) and non-aligned first fragments (SS!=00)
    printf '%s' "$base" | sed -nE 's/.*_([0-9]{8}_[0-9]{4})[0-9]{2}.*/\1/p'
}

apply_storage_mode_overrides() {
    # Runtime-only overrides; do not edit edgeconf.
    # If SD is not OK, do not write to SD. Keep committing in RAM-only.
    local disable_file="${SD_WRITE_DISABLE_FILE:-$SD_WRITE_DISABLE_FILE_DEFAULT}"
    if ! is_sd_ok || [ -f "$disable_file" ]; then
        final_path="${RAM_ONLY_FINAL_PATH:-$RAM_ONLY_FINAL_PATH_DEFAULT}"
        sd_tmp_path="$tmp_path"
    else
        # Restore snapshot values loaded at process start.
        # This avoids depending on live JSON reloads while still allowing SD OK/BAD transitions.
        if [ -n "$final_path_cfg" ]; then
            final_path="$final_path_cfg"
        fi
        if [ -n "$sd_tmp_path_cfg" ]; then
            sd_tmp_path="$sd_tmp_path_cfg"
        fi
    fi
}

# Cache variables for session list
_SESSIONS_CACHE_DIR=""
_SESSIONS_CACHE_TIME=0
_SESSIONS_CACHE_RESULT=""
_SESSIONS_CACHE_TTL=${SESSIONS_CACHE_TTL:-10}  # Default 10 seconds TTL

list_sessions_in_dir_sorted() {
    local dir="$1"
    local now=$(date +%s)

    # Check cache validity
    if [ "$dir" = "$_SESSIONS_CACHE_DIR" ] && \
       [ $((now - _SESSIONS_CACHE_TIME)) -lt "$_SESSIONS_CACHE_TTL" ]; then
        printf '%s\n' "$_SESSIONS_CACHE_RESULT"
        return
    fi

    # Cache miss: scan directory and build result
    declare -A _seen
    local f base sid

    [ -d "$dir" ] || return 0
    for f in "$dir"/*; do
        [ -f "$f" ] || continue
        base=$(basename "$f")
        case "$base" in
            *.part) continue;;
        esac
        sid=$(extract_session_id_from_filename "$base")
        [ -n "$sid" ] || continue
        _seen["$sid"]=1
    done

    if [ ${#_seen[@]} -gt 0 ]; then
        _SESSIONS_CACHE_RESULT=$(printf '%s\n' "${!_seen[@]}" | sort)
    else
        _SESSIONS_CACHE_RESULT=""
    fi

    # Update cache metadata
    _SESSIONS_CACHE_DIR="$dir"
    _SESSIONS_CACHE_TIME="$now"

    printf '%s\n' "$_SESSIONS_CACHE_RESULT"
}

delete_session_in_dir() {
    local dir="$1"
    local sid="$2"

    [ -d "$dir" ] || return 1
    # mp4/ts
    # seconds can be non-00 for the first fragment after restart
    rm -f "$dir"/*"${sid}"??-ch*.mp4 2>/dev/null
    rm -f "$dir"/*"${sid}"??-ch*.ts 2>/dev/null
    rm -f "$dir"/*"${sid}"??-vib.bin 2>/dev/null
    # subtitle (naming may vary; keep it broad but still tied to sid)
    rm -f "$dir"/*"${sid}"*data*.srt 2>/dev/null
    rm -f "$dir"/*"${sid}"*.srt 2>/dev/null
}

get_df_usage_pct() {
    local dir="$1"
    df -P "$dir" 2>/dev/null | awk 'NR==2 {gsub(/%/,"",$5); print $5}'
}

# inode 사용률(%). vfat 처럼 inode 를 세지 않는 파일시스템은 이 칸이 "-" 라서, 숫자가 아니면
# 빈 값을 돌려준다. 호출하는 쪽은 빈 값이면 inode 조건을 건너뛴다(#251).
get_df_inode_pct() {
    local dir="$1"
    df -Pi "$dir" 2>/dev/null | awk 'NR==2 {gsub(/%/,"",$5); if ($5 ~ /^[0-9]+$/) print $5}'
}

# SD-side emergency: evict oldest fragments at file granularity until df% drops below stop_pct.
# Bypasses session protect; preserves the single newest fragment.
emergency_evict_oldest_fragments_pct() {
    local dir="$1"
    local stop_pct="$2"
    local files
    [ -d "$dir" ] || return 0
    mapfile -t files < <(find "$dir" -maxdepth 1 -type f \
        \( -name '*.mp4' -o -name '*.ts' -o -name '*.srt' \
           -o -name '*-vib.bin' -o -name '*.part' \) \
        -printf '%T@\t%p\n' 2>/dev/null | sort -n | awk -F'\t' '{print $2}')
    local n=${#files[@]}
    [ "$n" -le 1 ] && return 0
    local last_idx=$((n - 1))
    local i=0 removed=0 cur=""
    for (( i=0; i<last_idx; i++ )); do
        rm -f "${files[$i]}" 2>/dev/null && ((removed++))
        if [ -n "$stop_pct" ]; then
            cur=$(get_df_usage_pct "$dir")
            [ -n "$cur" ] && [ "$cur" -lt "$stop_pct" ] && break
        fi
    done
    if [ "$removed" -gt 0 ]; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] SD emergency evict: removed $removed fragments (now ${cur:-?}%, dir=$dir)"
    fi
}

enforce_sd_retention_if_needed() {
    local target_dir="$1"
    local warn_pct=${WARN_PCT:-$WARN_PCT_DEFAULT}
    local crit_pct=${CRIT_PCT:-$CRIT_PCT_DEFAULT}
    local protect_n=${PROTECT_RECENT_SESSIONS:-$PROTECT_RECENT_SESSIONS_DEFAULT}
    local usage sid
    local sessions keep_line

    # Skip retention if filesystem is read-only — and force-disable SD writes to fall back to RAM-only.
    # Without this, RAM-only fallback never engages and gstApp keeps hitting EROFS/ENOSPC on SD.
    if ! touch "$target_dir/.retention_rw_test" 2>/dev/null; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] retention: SD read-only — force-disable SD writes ($target_dir)"
        : > "${SD_WRITE_DISABLE_FILE:-$SD_WRITE_DISABLE_FILE_DEFAULT}" 2>/dev/null
        return 1
    fi
    rm -f "$target_dir/.retention_rw_test" 2>/dev/null

    # Optimization: df check interval (check every N deletions instead of every loop)
    local df_check_interval=5
    local delete_count=0

    usage=$(get_df_usage_pct "$target_dir")
    [ -n "$usage" ] || return 0

    if [ "$usage" -lt "$warn_pct" ]; then
        return 0
    fi

    if [ "$usage" -ge "$crit_pct" ]; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] retention: disk usage ${usage}% >= ${crit_pct}% (dir=$target_dir)"
    else
        logger -p local0.error "[$KEY][$tag:$LINENO] retention: disk usage ${usage}% >= ${warn_pct}% (dir=$target_dir)"
    fi

    sessions=$(list_sessions_in_dir_sorted "$target_dir")
    [ -n "$sessions" ] || return 0

    # Compute protected newest sessions
    keep_line=$(printf '%s\n' "$sessions" | tail -n "$protect_n" | tr '\n' '|' | sed 's/|$//')

    while :; do
        sid=$(printf '%s\n' "$sessions" | head -n 1)
        [ -n "$sid" ] || break

        if [ -n "$keep_line" ] && printf '%s\n' "$sid" | grep -qE "^(${keep_line})$"; then
            logger -p local0.warning "[$KEY][$tag:$LINENO] retention: only protected sessions remain; cannot delete further"
            break
        fi

        logger -p local0.notice "[$KEY][$tag:$LINENO] retention: deleting session $sid"
        delete_session_in_dir "$target_dir" "$sid"
        ((delete_count++))

        # Optimization: update list using tail to skip deleted session (avoids re-scanning)
        sessions=$(printf '%s\n' "$sessions" | tail -n +2)
        [ -n "$sessions" ] || break

        # Optimization: check df only every N deletions
        if [ $((delete_count % df_check_interval)) -eq 0 ]; then
            usage=$(get_df_usage_pct "$target_dir")
            [ -n "$usage" ] || break
            [ "$usage" -lt "$warn_pct" ] && break
        fi
    done

    # Hard cap fallback: bypass session protect when SD usage extreme.
    # Triggers on oversized single session, all-.part state, or orphan-named files.
    local hard_pct=${SD_HARD_CAP_PCT:-$SD_HARD_CAP_PCT_DEFAULT}
    usage=$(get_df_usage_pct "$target_dir")
    if [ -n "$usage" ] && [ "$usage" -ge "$hard_pct" ]; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] SD HARD CAP: ${usage}% >= ${hard_pct}% (bypass protect)"
        emergency_evict_oldest_fragments_pct "$target_dir" "$warn_pct"
    fi
}

update_sd_write_disable_flag() {
    local target_dir="$1"
    local disable_file="${SD_WRITE_DISABLE_FILE:-$SD_WRITE_DISABLE_FILE_DEFAULT}"
    local warn_pct=${WARN_PCT:-$WARN_PCT_DEFAULT}
    local crit_pct=${CRIT_PCT:-$CRIT_PCT_DEFAULT}
    local usage inode_pct

    usage=$(get_df_usage_pct "$target_dir")
    [ -n "$usage" ] || return 0

    # Inode exhaustion watchdog: df-block can be fine while ext4 inodes are full.
    # Many small files (.srt / -vib.bin) accumulate faster than block usage.
    inode_pct=$(get_df_inode_pct "$target_dir")

    if [ "$usage" -ge "$crit_pct" ]; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] CRITICAL: disk usage ${usage}% >= ${crit_pct}% (disable SD writes)"
        : > "$disable_file"
    elif [ -n "$inode_pct" ] && [ "$inode_pct" -ge "$crit_pct" ]; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] CRITICAL: SD inode ${inode_pct}% >= ${crit_pct}% (disable SD writes)"
        : > "$disable_file"
    elif [ -f "$disable_file" ] && [ "$usage" -lt "$warn_pct" ] && \
         { [ -z "$inode_pct" ] || [ "$inode_pct" -lt "$warn_pct" ]; }; then
        rm -f "$disable_file"
        logger -p local0.notice "[$KEY][$tag:$LINENO] disk usage ${usage}% inode ${inode_pct:-?}% < ${warn_pct}% (re-enable SD writes)"
    fi
}

get_dir_size_bytes() {
    local dir="$1"
    du -sb "$dir" 2>/dev/null | awk '{print $1}'
}

# Emergency: evict oldest fragments at file granularity, ignoring session protect.
# Used when RAM hard cap or /dev/shm panic threshold is hit.
# Always preserves the single newest fragment so an active recording can continue.
emergency_evict_oldest_fragments() {
    local dir="$1"
    local target_size="$2"
    local files
    [ -d "$dir" ] || return 0
    mapfile -t files < <(find "$dir" -maxdepth 1 -type f \
        \( -name '*.mp4' -o -name '*.ts' -o -name '*.srt' \
           -o -name '*-vib.bin' -o -name '*.part' \) \
        -printf '%T@\t%p\n' 2>/dev/null | sort -n | awk -F'\t' '{print $2}')
    local n=${#files[@]}
    [ "$n" -le 1 ] && return 0
    local last_idx=$((n - 1))
    local i=0 removed=0 cur
    for (( i=0; i<last_idx; i++ )); do
        rm -f "${files[$i]}" 2>/dev/null && ((removed++))
        if [ -n "$target_size" ]; then
            cur=$(get_dir_size_bytes "$dir")
            [ -n "$cur" ] && [ "$cur" -le "$target_size" ] && break
        fi
    done
    if [ "$removed" -gt 0 ]; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] emergency evict: removed $removed oldest fragments (dir=$dir)"
    fi
}

ram_fs_panic() {
    local pct
    pct=$(df -P /dev/shm 2>/dev/null | awk 'NR==2 {gsub(/%/,"",$5); print $5}')
    [ -n "$pct" ] || return 1
    [ "$pct" -ge "${RAM_FS_PANIC_PCT:-$RAM_FS_PANIC_PCT_DEFAULT}" ]
}

enforce_ram_cap_if_needed() {
    local target_dir="$final_path"
    local cap_bytes=${RAM_CAP_BYTES:-$RAM_CAP_BYTES_DEFAULT}
    local protect_n=${PROTECT_RECENT_SESSIONS:-$PROTECT_RECENT_SESSIONS_DEFAULT}
    local size sid
    local sessions keep_line

    size=$(get_dir_size_bytes "$target_dir")
    [ -n "$size" ] || return 0
    if [ "$size" -le "$cap_bytes" ]; then
        return 0
    fi

    logger -p local0.error "[$KEY][$tag:$LINENO] RAM cap: ${size}B > ${cap_bytes}B (dir=$target_dir)"

    sessions=$(list_sessions_in_dir_sorted "$target_dir")
    [ -n "$sessions" ] || return 0
    keep_line=$(printf '%s\n' "$sessions" | tail -n "$protect_n" | tr '\n' '|' | sed 's/|$//')

    while :; do
        size=$(get_dir_size_bytes "$target_dir")
        [ -n "$size" ] || break
        [ "$size" -gt "$cap_bytes" ] || break

        sid=$(printf '%s\n' "$sessions" | head -n 1)
        [ -n "$sid" ] || break

        if [ -n "$keep_line" ] && printf '%s\n' "$sid" | grep -qE "^(${keep_line})$"; then
            logger -p local0.warning "[$KEY][$tag:$LINENO] RAM cap: only protected sessions remain; cannot delete further"
            break
        fi

        logger -p local0.notice "[$KEY][$tag:$LINENO] RAM cap: deleting session $sid"
        delete_session_in_dir "$target_dir" "$sid"

        sessions=$(list_sessions_in_dir_sorted "$target_dir")
        [ -n "$sessions" ] || break
    done

    # Hard cap fallback: bypass session protect when emergency cap exceeded.
    # Triggers when only protected sessions remain but size still over hard cap
    # (e.g., a single oversized session, all-.part state, orphan-named files).
    local hard_cap=${RAM_HARD_CAP_BYTES:-$RAM_HARD_CAP_BYTES_DEFAULT}
    size=$(get_dir_size_bytes "$target_dir")
    if [ -n "$size" ] && [ "$size" -gt "$hard_cap" ]; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] RAM HARD CAP: ${size}B > ${hard_cap}B (bypass protect)"
        emergency_evict_oldest_fragments "$target_dir" "$cap_bytes"
    fi
}

# 완료된 세션의 모든 .part 파일 처리
ProcessCompletedSessions() {
    local done_file
    local timestamp
    local success_count=0
    local fail_count=0
    local tmp_dir sd_tmp_dir final_dir
    tmp_dir="${tmp_path%/}"
    sd_tmp_dir="${sd_tmp_path%/}"
    final_dir="${final_path%/}"
    local scan_dir part_file base
    local scan_dirs=("$tmp_dir")
    if [ "$sd_tmp_dir" != "$tmp_dir" ]; then
        scan_dirs+=("$sd_tmp_dir")
    fi
    declare -A processed_base

    for done_file in /tmp/session_*.all_done; do
        [ -f "$done_file" ] || continue

        # 타임스탬프 추출 (session_20260127_1430.all_done -> 20260127_1430)
        timestamp=$(basename "$done_file" | sed 's/session_\(.*\)\.all_done/\1/')

        # [보호 로직] 현재 시각(분)과 동일한 세션은 아직 녹화 중일 가능성이 크므로 미룸
        # 예: 02:10:04에 0210 세션이 완료되었다고 오더라도, 02:10:59까지는 0210 세션을 유지함
        current_min_ts=$(date '+%Y%m%d_%H%M')
        if [ "$timestamp" = "$current_min_ts" ]; then
            # logger -p local0.debug "[$KEY][$tag:$LINENO] postponing current session: $timestamp"
            continue
        fi

        # Reset per marker
        processed_base=()

        logger -p local0.notice "[$KEY][$tag:$LINENO] processing session: $timestamp"

        # 해당 타임스탬프의 모든 .part 파일 처리
        # - Scan both tmp_path and sd_tmp_path to handle crash windows (Stage1 done, Stage2 pending)
        for scan_dir in "${scan_dirs[@]}"; do
            [ -d "$scan_dir" ] || continue
            for part_file in "$scan_dir"/*"${timestamp}"*.part \
                             "$scan_dir"/*"${timestamp}"*.mp4 \
                             "$scan_dir"/*"${timestamp}"*.ts \
                             "$scan_dir"/*"${timestamp}"*.srt \
                             "$scan_dir"/*"${timestamp}"*-vib.bin; do
                [ -f "$part_file" ] || continue

                base=$(basename "$part_file")
                # Only mark as processed on success; if tmp attempt fails, allow sd_tmp attempt.
                if [ "${processed_base[$base]+x}" = "x" ]; then
                    continue
                fi

                if MovePartFile "$part_file"; then
                    ((success_count++))
                    processed_base[$base]=1
                else
                    ((fail_count++))
                fi
            done
        done

        # The storage mode may have changed in MovePartFile.
        final_dir="${final_path%/}"
        if ! sync -f "$final_dir" 2>/dev/null; then
            # All per-file renames may have succeeded, but the final
            # directory is not durably verified. Preserve all_done.
            fail_count=$((fail_count + 1))
            logger -p local0.error "[$KEY][$tag:$LINENO] session $timestamp final directory sync failed; marker kept"
        fi

        # A successful move alone does not establish a complete session.
        # Validate every enabled camera and optional SRT in the final path.
        local ch flag final_file found_video enabled_count=0 missing_final=0
        local final_ext="mp4"
        [ "$muxer" = "ts" ] && final_ext="ts"
        for ch in 0 1 2 3; do
            flag="cam_ch${ch}"
            case "${!flag:-}" in
                true)
                    enabled_count=$((enabled_count + 1))
                    found_video=0
                    for final_file in "$final_dir"/"${vhl_name}_${timestamp}"[0-5][0-9]"-ch${ch}.${final_ext}"; do
                        if [ -f "$final_file" ] && [ ! -L "$final_file" ] && [ -s "$final_file" ]; then
                            found_video=1
                            break
                        fi
                    done
                    [ "$found_video" -eq 1 ] || missing_final=1
                    ;;
                false) ;;
                *) missing_final=1 ;; # Unknown channel configuration
            esac
        done
        [ "$enabled_count" -gt 0 ] || missing_final=1
        case "${srt_en:-}" in
            true)
                final_file="$final_dir/${vhl_name}_${timestamp}00-data.srt"
                if [ ! -f "$final_file" ] || [ -L "$final_file" ] || [ ! -s "$final_file" ]; then
                    missing_final=1
                fi
                ;;
            false) ;;
            *) missing_final=1 ;; # Do not assume unknown SRT state is disabled
        esac

        if [ "$fail_count" -eq 0 ] && [ "$success_count" -gt 0 ] && [ "$missing_final" -eq 0 ]; then
            rm -f "$done_file"
            logger -p local0.notice "[$KEY][$tag:$LINENO] session $timestamp completed: $success_count moved; all enabled files found"
        elif [ "$fail_count" -gt 0 ]; then
            logger -p local0.error "[$KEY][$tag:$LINENO] session $timestamp: $success_count moved, $fail_count failed; marker kept"
        else
            logger -p local0.warning "[$KEY][$tag:$LINENO] session $timestamp incomplete (moved=$success_count enabled=$enabled_count missing=$missing_final); marker kept"
        fi

        # 카운터 초기화
        success_count=0
        fail_count=0
    done
}

# Stale .part 파일 정리 (10분 이상 방치된 파일)
CleanupStalePartFiles() {
    local state_file="${PART_STATE_FILE:-$PART_STATE_FILE_DEFAULT}"
    local stable_window_sec=${STABLE_WINDOW_SEC:-$STABLE_WINDOW_SEC_DEFAULT}
    local interval_sec=${MAINTENANCE_INTERVAL_SEC:-$MAINTENANCE_INTERVAL_SEC_DEFAULT}
    local stable_needed=$(( (stable_window_sec + interval_sec - 1) / interval_sec ))
    local protect_n=${PROTECT_RECENT_SESSIONS:-$PROTECT_RECENT_SESSIONS_DEFAULT}

     local tmp_dir="${tmp_path%/}"
     local sd_tmp_dir="${sd_tmp_path%/}"
     local scan_dirs=("$tmp_dir")
     if [ "$sd_tmp_dir" != "$tmp_dir" ]; then
         scan_dirs+=("$sd_tmp_dir")
     fi

     # gstApp writes real start time (seconds can be non-00) into this file.
     # File names are always HHMM00, so the first fragment after app start can be shorter.
     # When that happens, do NOT delete the HHMM00 .part for that minute as "stale".
     local start_time start_sid start_sec
     start_time=$(cat /tmp/start_video_time_chk 2>/dev/null | tr -d '\n')
     start_sid=$(printf '%s' "$start_time" | sed -nE 's/^([0-9]{8}) ([0-9]{2}):([0-9]{2}):([0-9]{2}).*/\1_\2\3/p')
     start_sec=$(printf '%s' "$start_time" | sed -nE 's/^([0-9]{8}) ([0-9]{2}):([0-9]{2}):([0-9]{2}).*/\4/p')

    declare -A prev_size
    declare -A stable_cnt
    declare -A present

    local line path size cnt
    local removed_count=0
    local sid base keep_line
    local recent_sessions

    if [ -f "$state_file" ]; then
        while IFS=$'\t' read -r path size cnt; do
            [ -n "$path" ] || continue
            prev_size["$path"]="$size"
            stable_cnt["$path"]="$cnt"
        done < "$state_file"
    fi

    # Build protected recent session list based on current part files in tmp_path + sd_tmp_path
    recent_sessions=$(for scan_dir in "${scan_dirs[@]}"; do
        [ -d "$scan_dir" ] || continue
        for f in "$scan_dir"/*.part; do
            [ -f "$f" ] || continue
            base=$(basename "$f")
            sid=$(extract_session_id_from_filename "$base")
            [ -n "$sid" ] && printf '%s\n' "$sid"
        done
    done | sort -u)
    keep_line=$(printf '%s\n' "$recent_sessions" | tail -n "$protect_n" | tr '\n' '|' | sed 's/|$//')

    # Scan candidates: tmp_path and (if different) sd_tmp_path
    for scan_dir in "${scan_dirs[@]}"; do
        [ -d "$scan_dir" ] || continue
        for part_file in "$scan_dir"/*.part; do
            [ -f "$part_file" ] || continue
            present["$part_file"]=1
            size=$(stat -c %s "$part_file" 2>/dev/null)
            [ -n "$size" ] || continue

            if [ "${prev_size[$part_file]+x}" = "x" ] && [ "${prev_size[$part_file]}" = "$size" ]; then
                stable_cnt["$part_file"]=$(( ${stable_cnt[$part_file]:-0} + 1 ))
            else
                prev_size["$part_file"]="$size"
                stable_cnt["$part_file"]=0
            fi

            base=$(basename "$part_file")
            sid=$(extract_session_id_from_filename "$base")

            # Skip if session is protected or commit marker exists
            if [ -n "$sid" ]; then
                if [ -n "$keep_line" ] && printf '%s\n' "$sid" | grep -qE "^(${keep_line})$"; then
                    continue
                fi
                if [ -f "/tmp/session_${sid}.all_done" ]; then
                    continue
                fi
            fi

            # Stale 판단: size-stable for N maintenance cycles
            if [ "${stable_cnt[$part_file]:-0}" -ge "$stable_needed" ]; then
                if [ "$scan_dir" = "$sd_tmp_dir" ] && [ "$tmp_dir" != "$sd_tmp_dir" ]; then
                    logger -p local0.warning "[$KEY][$tag:$LINENO] stale sd_tmp part: $base (stable_cnt=${stable_cnt[$part_file]})"
                    if MovePartFile "$part_file"; then
                        logger -p local0.notice "[$KEY][$tag:$LINENO] recovered stale: $base"
                    else
                        # Do not delete on recovery failure; keep for next retry / manual inspection.
                        logger -p local0.error "[$KEY][$tag:$LINENO] recovery failed, keeping: $base"
                    fi
                else
                    # tmp_path stale cleanup caveat:
                    # The first fragment after app start/restart can start at non-00 seconds (shorter duration),
                    # but the file name still uses HHMM00. Do NOT treat that first HHMM00 file as stale.
                    if [ "$scan_dir" = "$tmp_dir" ]; then
                        if [ -n "$start_sid" ] && [ -n "$start_sec" ] && [ "$start_sec" != "00" ] && [ -n "$sid" ] && [ "$sid" = "$start_sid" ]; then
                            logger -p local0.notice "[$KEY][$tag:$LINENO] skip stale delete (first short fragment minute): $base (start_time=$start_time)"
                            continue
                        fi

                        if [ -z "$sid" ]; then
                            logger -p local0.notice "[$KEY][$tag:$LINENO] skip stale delete (unrecognized filename): $base"
                            continue
                        fi
                    fi

                    logger -p local0.info "[$KEY][$tag:$LINENO] removing stale part: $base (stable_cnt=${stable_cnt[$part_file]})"
                    rm -f "$part_file"
                fi

                unset prev_size["$part_file"]
                unset stable_cnt["$part_file"]
                ((removed_count++))
            fi
        done
    done

    # Rewrite state file (drop entries not present)
    : > "$state_file"
    for path in "${!prev_size[@]}"; do
        [ "${present[$path]+x}" = "x" ] || continue
        printf '%s\t%s\t%s\n' "$path" "${prev_size[$path]}" "${stable_cnt[$path]:-0}" >> "$state_file"
    done

    if [ $removed_count -gt 0 ]; then
        logger -p local0.notice "[$KEY][$tag:$LINENO] processed $removed_count stale .part files"
    fi
}

BackfillRamRecordingsToSd() {
    local ram_final_dir="${RAM_ONLY_FINAL_PATH:-$RAM_ONLY_FINAL_PATH_DEFAULT}"
    local sd_final_dir="${final_path_cfg%/}"
    local publish_tool="${FINALIZER_NOREPLACE_TOOL:-/opt/pim/bin/finalizer_noreplace}"
    local moved_count=0
    local fail_count=0
    local now_ts mtime src dst base stage_dir stage_tmp

    if [ -z "$sd_final_dir" ] || [ "$sd_final_dir" = "$ram_final_dir" ]; then
        return 0
    fi
    [ -d "$ram_final_dir" ] || return 0
    # Never create a recording directory under a missing SD mountpoint.
    [ -d "$sd_final_dir" ] || return 1
    if [ ! -x "$publish_tool" ] || [ -L "$publish_tool" ]; then
        logger -p local0.error "[$KEY][$tag:$LINENO] RAM backfill publisher absent or untrusted"
        return 1
    fi

    now_ts=$(date +%s)
    for src in "$ram_final_dir"/*.mp4 "$ram_final_dir"/*.ts \
               "$ram_final_dir"/*.srt "$ram_final_dir"/*-vib.bin; do
        [ -f "$src" ] || continue
        if [ -L "$src" ] || [ ! -s "$src" ]; then
            fail_count=$((fail_count + 1))
            logger -p local0.warning "[$KEY][$tag:$LINENO] RAM backfill rejects invalid source: $src"
            continue
        fi

        # The existing 10-second quiet-time heuristic is NOT proof that
        # a recorder has closed its write FD. Retain the board lifecycle gate.
        mtime=$(stat -c %Y "$src" 2>/dev/null || echo 0)
        if [ "$mtime" -gt 0 ] && [ $((now_ts - mtime)) -lt 10 ]; then
            continue
        fi

        base=$(basename "$src")
        dst="$sd_final_dir/$base"
        if [ -e "$dst" ] || [ -L "$dst" ]; then
            # Matching sizes (or even matching content hashes) cannot prove
            # either writer FD was closed; NEVER unlink RAM on collision.
            # The old .ramdup.$(date +%s) destination also risked clobber.
            fail_count=$((fail_count + 1))
            logger -p local0.warning "[$KEY][$tag:$LINENO] RAM backfill collision, both files retained: $base"
            continue
        fi

        # Cross-filesystem RAM -> SD cannot be renamed directly. Stage a
        # private, complete SD copy before the atomic NOREPLACE rename.
        stage_dir=$(mktemp -d "$sd_final_dir/.finalizer-backfill.XXXXXXXX") || {
            fail_count=$((fail_count + 1))
            continue
        }
        stage_tmp="$stage_dir/$base"
        if ! (umask 022; cp --preserve=timestamps -- "$src" "$stage_tmp"); then
            command rm -f -- "$stage_tmp"
            rmdir -- "$stage_dir" 2>/dev/null || true
            fail_count=$((fail_count + 1))
            continue
        fi
        if ! sync -f "$stage_tmp" 2>/dev/null; then
            command rm -f -- "$stage_tmp"
            rmdir -- "$stage_dir" 2>/dev/null || true
            fail_count=$((fail_count + 1))
            continue
        fi
        if ! "$publish_tool" "$stage_tmp" "$dst"; then
            command rm -f -- "$stage_tmp"
            rmdir -- "$stage_dir" 2>/dev/null || true
            fail_count=$((fail_count + 1))
            continue
        fi
        # The rename has committed the name, but we cannot remove the RAM
        # original until destination data and parent directory are synced.
        if ! rmdir -- "$stage_dir"; then
            fail_count=$((fail_count + 1))
            continue
        fi
        if ! sync -f "$dst" 2>/dev/null || ! sync -f "$sd_final_dir" 2>/dev/null; then
            logger -p local0.error "[$KEY][$tag:$LINENO] RAM backfill sync unverified: $base"
            fail_count=$((fail_count + 1))
            continue
        fi
        if ! rm -- "$src"; then
            fail_count=$((fail_count + 1))
            logger -p local0.error "[$KEY][$tag:$LINENO] RAM source cleanup failed: $base"
            continue
        fi
        moved_count=$((moved_count + 1))
    done

    if [ "$moved_count" -gt 0 ] || [ "$fail_count" -gt 0 ]; then
        logger -p local0.notice "[$KEY][$tag:$LINENO] RAM backlog backfill: moved=$moved_count failed=$fail_count ($ram_final_dir -> $sd_final_dir)"
        # A confirmed final arrival updates heartbeat, not mere collisions.
        if [ "$moved_count" -gt 0 ]; then
            date +%s > "$FINAL_HEARTBEAT_FILE" 2>/dev/null
        fi
    fi
    [ "$fail_count" -eq 0 ]
}

# Final-path telemetry 1줄 갱신. 외부 모니터(pim_guardian 등)에서 읽어 사용.
# 형식: <status> <last_arrival_age_sec | stall_cnt> <window_min> <epoch_now>
_write_final_health() {
    local status="$1"
    local metric="$2"
    local window_min_local=$(( rec_min * 2 ))
    [ "$window_min_local" -lt 2 ] && window_min_local=2
    printf '%s %s %s %s\n' \
        "$status" "$metric" "$window_min_local" "$(date +%s)" \
        > "$FINAL_HEALTH_FILE" 2>/dev/null
}

# Final-path 정체 감시.
# 조각은 계속 생기는데 final_path에 새 ${vhl_name}_* 파일이 (rec_min × 2)분과 여유
# (file_check_delay + startup_grace_extra_sec) 동안 도착하지 않으면 .all_done 마커 누락 등으로 인한
# 사일런트 정체로 판단하고 복구를 요청한다.
# (사용자 우선순위: "정체가 침묵하는 게 진짜 문제, 복구만 되면 OK")
#
# 가드:
#   - RAM-only 모드에서는 final_path_cfg(SD)가 의도적으로 안 쓰임 → skip
#   - 녹화 비활성(cap_record_en=false 또는 모든 채널 disabled) → skip
#   - 이미 재시작/kill 사이클 진행 중 → skip
#   - 지금 떠 있는 앱 인스턴스가 조각을 연 것을 데몬이 본 뒤로 위 시간이 지나기 전 → skip
# Escalation (사용자 escalation 정책: 정체 지속 시 단계적 강도 증가. 판정 한 번에 한 단계이고
# 요청이 접수됐을 때만 센다):
#   stall_cnt 1-2: gstapp_restart
#   stall_cnt 3  : module_reload (cooldown 무관, 정체는 cooldown보다 우선)
#   stall_cnt 4  : camera_hard_reset (모듈 재적재 뒤에도 정체가 남으면 같은 동작을 되풀이하지 않는다, #192)
#   stall_cnt 5+ : reboot_fallback (file_chk_reboot=true 시. 아니면 카운터를 0 으로)
#
# 이 감시의 시각은 모두 /proc/uptime(단조 시계) 초다. 벽시계는 RTC 설정과 NTP 가 옮긴다. 도착은 도착
# 시각 파일의 내용이 바뀐 것으로 알아보고, 그 값(벽시계)끼리는 빼지 않는다(#247).
#   final_watch_since  감시를 건 시각. 0 이면 대기(앱 인스턴스가 조각을 열기를 기다린다).
#   final_watch_pids   감시를 걸 때의 앱 pid 목록. 판정 직전에 다시 비교한다.
#   final_hb_seen      마지막으로 본 도착 시각 파일의 내용. 데몬이 뜰 때 있던 값은 도착으로 치지 않는다.
#   final_hb_seen_up   그 내용이 바뀐 것을 본 시각. 0 이면 데몬이 뜬 뒤로 도착을 본 적이 없다.
final_watch_since=0
final_watch_pids=""
final_hb_seen=""
{ read -r final_hb_seen < "$FINAL_HEARTBEAT_FILE" || [ -n "$final_hb_seen" ]; } 2>/dev/null || final_hb_seen=""
final_hb_seen_up=0

_final_watch_uptime_into() {
    local _fwu_up=""
    { read -r _fwu_up _ < "${PIM_CAMERA_PROCESS_ROOT:-/proc}/uptime"; } 2>/dev/null || return 1
    _fwu_up=${_fwu_up%.*}
    [[ "$_fwu_up" =~ ^[0-9]+$ ]] || return 1
    [ "$_fwu_up" -gt 0 ] || return 1
    printf -v "$1" '%s' "$_fwu_up"
}

# --- file_check_reboot 가 꺼져 있을 때의 사다리 대기 (#192) -------------------------------------------
# 재부팅으로 넘어가지 않는 설정에서는 사다리가 한계를 넘으면 횟수를 0 으로 되돌린다. 곧바로 다시 세면 증상이
# 남아 있는 동안 재시작·재적재·하드 리셋이 쉬지 않고 되풀이된다(.6 2026-11-24 실측 약 4분 주기). 끊김 주기
# 복구와 같은 간격(DISCONNECT_INIT_CAM_INTERVAL_SEC, 기본 180초)만큼 쉰 뒤 1 부터 다시 센다.
# 쉬는 동안 파일 검사·시작 마커·드라이버 미적재·최종 경로 정체 사다리는 세지도 요청하지도 않는다. 끊김
# 주기 복구와 liveness 는 그대로 돈다. 쉬는 시간은 증상이 사라져도 줄지 않는다(끊김 주기와 같은 방식).
# 간격을 아주 짧게 설정해도 하드 리셋이 연달아 나가지 않게 하한을 둔다. 시각은 /proc/uptime 이다.
LADDER_RETRY_MIN_SEC=60
ladder_hold_until=0
ladder_hold_log_up=0
ladder_retry_interval_into() {
    local _lri=${DISCONNECT_INIT_CAM_INTERVAL_SEC:-}
    [[ "$_lri" =~ ^[0-9]+$ ]] || _lri=${DISCONNECT_INIT_CAM_INTERVAL_SEC_DEFAULT:-180}
    # 설정이 "0180" 같은 문자열이면 산술식이 8진수로 읽는다. 8·9 가 있으면 산술 오류가 본문 루프를
    # 통째로 버리므로(데몬이 rc 0 으로 끝난다) 10진으로 고쳐 둔다.
    _lri=$((10#$_lri))
    [ "$_lri" -ge "$LADDER_RETRY_MIN_SEC" ] || _lri=$LADDER_RETRY_MIN_SEC
    printf -v "$1" '%s' "$_lri"
}

# 사다리가 한계를 넘어 횟수를 되돌린 자리에서 부른다. 가동 시간을 못 읽으면 쉬지 않는다(예전 동작).
ladder_hold_start() {
    local up iv
    _final_watch_uptime_into up || return 0
    ladder_retry_interval_into iv
    ladder_hold_until=$((up + iv))
    ladder_hold_log_up=$up
    logger -p local0.notice "[$KEY][$tag:$LINENO] ladder paused for ${iv}s because file_check_reboot is not true"
}

# 쉬는 중이면 0 을 돌려준다. $1=이번에 건너뛰는 사유. 건너뛴 사실은 30초에 한 번만 남긴다.
ladder_on_hold() {
    local up
    [ "$ladder_hold_until" -gt 0 ] || return 1
    # 쉬는 중에 설정이 켜졌으면(apply-config) 곧바로 푼다. 켜진 설정에서는 사다리가 쉬지 않는다.
    if [[ "${file_chk_reboot:-}" == *"${ENABLE_VAL:-true}"* ]]; then
        ladder_hold_until=0
        return 1
    fi
    _final_watch_uptime_into up || return 1
    if [ "$up" -ge "$ladder_hold_until" ]; then
        ladder_hold_until=0
        return 1
    fi
    if [ $((up - ladder_hold_log_up)) -ge 30 ]; then
        ladder_hold_log_up=$up
        logger -p local0.notice "[$KEY][$tag:$LINENO] ladder paused, $((ladder_hold_until - up))s left: no request for $1"
    fi
    return 0
}

# 지금 떠 있는 카메라 앱의 pid 목록(오름차순, 공백 구분). 앱이 없으면 빈 값.
_final_watch_app_pids() {
    local app="" pids
    _cam_runtime_app_into app "$PIM_CAMERA_RUNTIME_JSON" 2>/dev/null || app=gstApp
    pids=$(pgrep -x "$app" 2>/dev/null | sort -n)
    printf '%s' "${pids//$'\n'/ }"
}

# 감시가 판정하지 않고 기다리는 동안의 상태. 복구를 요청해 둔 정체가 있으면 STALL 을 유지한다.
_final_watch_write_waiting() {
    if [ "$final_stall_cnt" -gt 0 ]; then
        _write_final_health "STALL" "$final_stall_cnt"
    else
        _write_final_health "WARMUP" "$1"
    fi
}

# 주 루프가 세션 파일에서 값을 읽었을 때 부른다. 세션 파일은 gstApp 만 쓰고(조각을 먼저 연 채널),
# 실행기가 앱을 띄우기 직전에 지우므로 "지금 인스턴스가 조각을 열었다"는 신호다. 분 경계 시작 마커는
# vcm 도 자기 일정대로 쓰기 때문에 이 신호로 쓸 수 없다(#247). 이미 감시 중이면 아무것도 하지 않는다.
FinalWatchNoteSession() {
    local up pids
    [ "$final_watch_since" -eq 0 ] || return 0
    _final_watch_uptime_into up || return 0
    pids=$(_final_watch_app_pids)
    [ -n "$pids" ] || return 0
    final_watch_pids=$pids
    final_watch_since=$up
}

CheckFinalArrival() {
    local final_dir="${final_path_cfg%/}"
    [ -d "$final_dir" ] || return 0

    # P0-1: RAM-only 모드에서는 SD 경로 검사 자체가 무의미.
    # P1-B: stall_cnt 는 리셋하지 않는다. flapping(SD가 OK/BAD를 빠르게 반복) 케이스에서
    # RAM_ONLY 진입마다 0으로 리셋하면 SD-OK 사이클에서 STALL이 감지되어도 다음 RAM_ONLY
    # 사이클에서 다시 리셋되어 escalation이 영영 진행되지 않는다.
    # 실제로 SD에 도착이 확인되거나(OK/OK_FB) 녹화 자체가 비활성(REC_DISABLED)일 때만 리셋.
    if is_ram_only_mode; then
        _write_final_health "RAM_ONLY" 0
        return 0
    fi

    # P1-B: 녹화 비활성 시 트리거 안 함.
    # 메인 루프(L1124, L1129)와 동일 조건을 사용:
    #   - 모든 카메라 채널 disabled
    #   - capture 모드(cap_en=true)인데 capture.record=false
    # cap_record_en 단독 체크는 잘못된 가드 (일반 녹화 단말이 cap_en=false, cap_record_en=false 케이스에서 오작동).
    if [[ "$csi1_en" -eq 0 ]] && [[ "$csi2_en" -eq 0 ]]; then
        final_stall_cnt=0
        _write_final_health "REC_DISABLED" 0
        return 0
    fi
    if [[ "$cap_en" == *"$ENABLE_VAL"* && "$cap_record_en" != *"$ENABLE_VAL"* ]]; then
        final_stall_cnt=0
        _write_final_health "REC_DISABLED" 0
        return 0
    fi

    # P0-2: 이미 재시작/kill 사이클 진행 중이면 중복 호출 차단
    if [ -f /tmp/init_cam_flag ] || [ -f /tmp/restart_flag ] || [ -f /tmp/kill_flag ]; then
        _write_final_health "BUSY" 0
        return 0
    fi

    # 도착이 없다고 보는 시간이자, 감시를 건 뒤 판정까지 두는 시간.
    # P2: rec_time*2 단독은 boundary case에 부족. file_check_delay (gstApp 첫 fragment 대기)
    # 와 startup_grace_extra_sec (앱 부팅 grace) 까지 포함하여 첫 판정의 false STALL을 차단한다.
    local window_min=$(( rec_min * 2 ))
    [ "$window_min" -lt 2 ] && window_min=2
    local limit_sec=$(( window_min * 60 + ${file_check_delay:-10} + ${startup_grace_extra_sec:-10} ))
    local up hb="" elapsed=0 age pids next action level

    if ! _final_watch_uptime_into up; then
        _final_watch_write_waiting 0
        return 0
    fi

    # 도착 관측. MovePartFile 과 backfill 이 도착할 때마다 도착 시각 파일을 다시 쓴다.
    if [ -f "$FINAL_HEARTBEAT_FILE" ]; then
        { read -r hb < "$FINAL_HEARTBEAT_FILE" || [ -n "$hb" ]; } 2>/dev/null || hb=""
    fi
    if [ -n "$hb" ] && [ "$hb" != "$final_hb_seen" ]; then
        final_hb_seen=$hb
        final_hb_seen_up=$up
    fi
    if [ "$final_hb_seen_up" -gt 0 ]; then
        age=$(( up - final_hb_seen_up ))
        if [ "$age" -lt "$limit_sec" ]; then
            final_stall_cnt=0
            _write_final_health "OK" "$age"
            return 0
        fi
    fi

    # 감시 대기: 지금 인스턴스가 조각을 연 것을 아직 못 봤거나, 본 지 limit_sec 가 지나지 않았다.
    [ "$final_watch_since" -eq 0 ] || elapsed=$(( up - final_watch_since ))
    if [ "$final_watch_since" -eq 0 ] || [ "$elapsed" -lt "$limit_sec" ]; then
        _final_watch_write_waiting "$elapsed"
        return 0
    fi

    # 2차 fallback: find -mmin (도착 시각 파일을 거치지 않고 도착한 파일이 있는지)
    if find "$final_dir" -maxdepth 1 -type f -name "${vhl_name}_*" \
            -mmin -"$window_min" -print -quit 2>/dev/null | grep -q .; then
        # 도착 시각 파일을 지금 써 둔다. 다음 호출이 내용 변화로 도착을 본다.
        date +%s > "$FINAL_HEARTBEAT_FILE" 2>/dev/null
        final_stall_cnt=0
        _write_final_health "OK_FB" 0
        return 0
    fi

    # 판정 직전에 인스턴스를 다시 본다. 감시를 건 뒤 앱이 바뀌었으면(다른 사다리의 재시작 등) 새
    # 인스턴스가 조각을 열 때까지 다시 기다린다. 앱이 없을 때는 시작 마커·파일 검사 쪽이 맡는다.
    pids=$(_final_watch_app_pids)
    if [ -z "$pids" ] || [ "$pids" != "$final_watch_pids" ]; then
        final_watch_since=0
        final_watch_pids=""
        _final_watch_write_waiting 0
        return 0
    fi

    # file_check_reboot 가 꺼진 채 사다리가 한계를 넘었으면 쉬는 동안의 정체는 세지도 요청하지도 않는다.
    # 감시는 아래와 같이 풀어, 같은 정체를 반복마다 다시 보지 않게 한다.
    if ladder_on_hold "final path stall"; then
        echo "NG" > "$FILE_CHECK"
        final_watch_since=0
        final_watch_pids=""
        _write_final_health "STALL" "$final_stall_cnt"
        return 0
    fi

    next=$(( final_stall_cnt + 1 ))
    logger -p local0.emerg "[$KEY][$tag:$LINENO] FINAL STALL: no new ${vhl_name}_* in ${final_dir} for >${window_min}m (stall_cnt=$next)"
    echo "NG" > "$FILE_CHECK"
    ladder_isp_evidence_log "final path stall"
    # 요청이 접수되든 아니든 다음 판정은 앱이 다시 조각을 열고 limit_sec 가 지난 뒤다. 유지보수 블록은
    # 시작 마커가 있는 동안 반복마다 돌므로, 여기서 감시를 풀지 않으면 같은 정체를 여러 번 센다.
    final_watch_since=0
    final_watch_pids=""

    if [ "$next" -le 2 ]; then
        action=gstapp_restart
        level=error
    elif [ "$next" -le 3 ]; then
        action=module_reload
        level=error
    elif [ "$next" -le 4 ]; then
        action=camera_hard_reset
        level=error
    elif [[ "$file_chk_reboot" == *"$ENABLE_VAL"* ]]; then
        action=reboot_fallback
        level=emerg
    else
        logger -p local0.notice "[$KEY][$tag:$LINENO] FINAL STALL persistent but file_chk_reboot=false — reset counter"
        final_stall_cnt=0
        ladder_hold_start
        _write_final_health "STALL" "$next"
        return 0
    fi
    logger -p "local0.$level" "[$KEY][$tag:$LINENO] FINAL STALL request $action (stall_cnt=$next)"
    if cam_submit_internal_action "$action" "final path stall count $next"; then
        final_stall_cnt=$next
        _write_final_health "STALL" "$final_stall_cnt"
    else
        # 거절된 요청(다른 요청이 진행 중이거나 lifecycle 이 ACTIVE 가 아님)은 단계로 세지 않는다.
        _write_final_health "BUSY" 0
    fi
}

# 고아 마커(짝 없는 .video_done / .srt_done) 정리.
# startup alignment 미수렴 transient 또는 비정상 종료로 같은 timestamp에 한 쪽 부분
# 마커만 남는 경우가 있다 (예: 1차 cycle에서 .all_done 생성·unlink 후 2차 cycle이
# video_done만 다시 만드는 케이스). 짝 없이 충분히 오래 남아있고 .all_done도 없으면 unlink.
# 현재 분 timestamp는 보호 (아직 짝이 생성될 가능성).
# 임계 시간은 rec_min(녹화 분할 분) × 3, 최소 2분 / 최대 30분으로 cap.
# (_write_final_health의 rec_min × 2 패턴과 일관성을 유지하되 cleanup은 더 보수적으로 잡음)
CleanupOrphanMarkers() {
    local maxage_min=$(( ${rec_min:-1} * 3 ))
    [ "$maxage_min" -lt 2 ] && maxage_min=2
    [ "$maxage_min" -gt 30 ] && maxage_min=30
    local current_min_ts
    current_min_ts=$(date '+%Y%m%d_%H%M')
    local now_epoch
    now_epoch=$(date +%s)
    local removed=0
    local marker base ts pair all_done age_min mtime

    for marker in /tmp/session_*.video_done /tmp/session_*.srt_done; do
        [ -f "$marker" ] || continue
        base=$(basename "$marker")
        # session_<ts>.video_done 또는 session_<ts>.srt_done에서 ts 추출
        ts=$(echo "$base" | sed -E 's/^session_(.+)\.(video|srt)_done$/\1/')
        # 현재 분 보호
        [ "$ts" = "$current_min_ts" ] && continue
        # 짝 마커 또는 all_done이 있으면 정상 처리 중 → skip
        case "$base" in
            *.video_done) pair="/tmp/session_${ts}.srt_done" ;;
            *.srt_done)   pair="/tmp/session_${ts}.video_done" ;;
        esac
        all_done="/tmp/session_${ts}.all_done"
        [ -f "$pair" ] && continue
        [ -f "$all_done" ] && continue
        # 마커가 maxage_min 이상 오래됐으면 unlink
        mtime=$(stat -c '%Y' "$marker" 2>/dev/null || echo "$now_epoch")
        age_min=$(( (now_epoch - mtime) / 60 ))
        if [ "$age_min" -ge "$maxage_min" ]; then
            rm -f "$marker"
            ((removed++))
            logger -p local0.notice "[$KEY][$tag:$LINENO] cleanup orphan marker: $base (age=${age_min}min)"
        fi
    done

    if [ "$removed" -gt 0 ]; then
        logger -p local0.info "[$KEY][$tag:$LINENO] cleaned $removed orphan marker(s)"
    fi
}

# Disk 사용량 체크
CheckDiskSpace() {
    # Panic watchdog: /dev/shm filesystem near-full → emergency evict regardless of cap state.
    # Last line of defense against tmpfs full (would block all subsequent .part writes).
    if is_ram_only_mode && [ -d "$final_path" ] && ram_fs_panic; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] /dev/shm panic threshold reached — emergency evict"
        emergency_evict_oldest_fragments "$final_path" \
            "${RAM_CAP_BYTES:-$RAM_CAP_BYTES_DEFAULT}"
    fi

    if ! is_ram_only_mode; then
        BackfillRamRecordingsToSd
    fi

    # SD OK: enforce retention against SD final path from config.
    if is_sd_ok; then
        if [ -n "$final_path_cfg" ] && [ -d "$final_path_cfg" ]; then
            # retention 은 SD 가 쓰기 불가일 때만 1 을 돌려주고 그때 쓰기 차단을 건다. 같은 주기에 해제
            # 판정을 하면 사용률만 보고 그 차단을 바로 지우므로, 쓸 수 있을 때만 판정한다(#251).
            if enforce_sd_retention_if_needed "$final_path_cfg"; then
                update_sd_write_disable_flag "$final_path_cfg"
            fi
            # Apply runtime overrides immediately when CRIT flips SD write state.
            apply_storage_mode_overrides
            # P0-2: update_sd_write_disable_flag가 막 sd_write_disabled를 제거했을 수 있다.
            # 이 경우 위쪽 첫 backfill은 is_ram_only_mode=true 상태에서 skip 되어,
            # 같은 사이클의 CheckFinalArrival이 SD 모드로 실행되는데 RAM backlog가 그대로
            # 남아 false STALL이 발생할 수 있다. 모드 복구 후 한 번 더 시도하여 차단한다.
            if ! is_ram_only_mode; then
                BackfillRamRecordingsToSd
            fi
        fi
    fi

    # Enforce RAM cap ONLY in RAM-only mode
    if is_ram_only_mode && [ -d "$final_path" ]; then
        enforce_ram_cap_if_needed
    fi
    return 0
}

if [ "${PIM_CAMERA_TEST_MONITOR_ONCE:-0}" != 1 ]; then
logger -p local0.emerg "[$KEY][$tag:$LINENO] cam-operate daemon start : Booting"
_cr_timing daemon_boot
#/opt/pim/bin/automnt_sd_for_emmc_boot.sh /mnt/sd_cam &
if cam_daemon_startup "$$"; then
    logger -p local0.notice "[$KEY][$tag:$LINENO] camera startup transaction ready"
else
    startup_rc=$?
    logger -p local0.emerg "[$KEY][$tag:$LINENO] camera startup transaction failed rc=$startup_rc"
    exit "$startup_rc"
fi
cam_liveness_init
modprobe rtc_ds1307
#/opt/pim/bin/start_cam.sh 20

FILE_="/tmp/start_video_time_chk"
SESSION_FILE_="/tmp/start_video_session_chk"
FILE_JSON="$PIM_CAMERA_RUNTIME_JSON"
FILE_JSON_="$PIM_CAMERA_RUNTIME_JSON"
FILE_CHECK=/tmp/file_check
FLAG_PATH=/tmp
ENABLE_VAL="true"
DISABLE_VAL="false"
retry=0
retry_boot=0
retry_total=0
ladder_hard_reset_sent=0
# ladder_hard_reset_sent: 이번 주기에 파일 검사·시작 마커 사다리가 camera_hard_reset 을 낸 적이 있으면 1 (#192).
# 두 사다리는 한계를 넘어도 이 값이 0 이면 포기(재부팅 요청이나 초기화·대기)하기 전에 하드 리셋을 한 번 낸다.
# 횟수를 0 으로 되돌리는 자리마다 바로 뒤에서 함께 내린다.
final_stall_cnt=0
#touch $FILE_

timer=0
mnt_path="/mnt/sd_cam"
tmp_path="/tmp"
start_f=0
curTimeEpoch=0
startTimeEpoch=0
diffEpoch=0
check_num=0
file_cnt=0
datetime=0
datetime_=0
file_check_delay=10
muxer=""
cap_en="false"
cap_record_en="false"
cap_rtsp_en="false"
startTime=""
startTime_=""
rec_time=0
rec_min=0
csi1_en=0
csi2_en=0
timestamp=0

GetConfig

if is_sd_ok; then
    logger -p local0.notice "[$KEY][$tag:$LINENO] sd flag is 1 or 2"
else
    logger -p local0.err "[$KEY][$tag:$LINENO] invalid sd flag or not exist"
    if [ "$tmp_path" != "/dev/shm" ]; then
        logger -p local0.emerg "[$KEY][$tag:$LINENO] fallback tmp_path(runtime only): $tmp_path -> /dev/shm"
        tmp_path="/dev/shm"
    fi
fi

apply_storage_mode_overrides

if [ ! -d "$tmp_path" ]; then
    mkdir -p "$tmp_path"
fi

if [ ! -d "$sd_tmp_path" ]; then
    mkdir -p "$sd_tmp_path"
fi

if [ ! -d "$final_path" ]; then
    mkdir -p "$final_path"
fi

GetConfig_
else
    timer=0
fi

logger -p local0.notice "[$KEY][$tag:$LINENO] ch0:$cam_ch0, ch1:$cam_ch1, ch2:$cam_ch2, ch3:$cam_ch3, srt:$srt_en, time_rec_en:$time_rec_en, vhl_name:$vhl_name, rec_time:$rec_time, rst_time:$rst_time, cap_en:$cap_en, mnt_path:$mnt_path, tmp_path:$tmp_path, sd_tmp_path:$sd_tmp_path, final_path:$final_path, app_delay:$app_delay, camera_startup_grace_sec:$camera_startup_grace_sec, muxer:$muxer, file_check_delay:$file_check_delay file_chk_reboot:$file_chk_reboot"

cam_monitor_reload_config() {
    if [ "${PIM_CAMERA_TEST_MONITOR_ONCE:-0}" = 1 ]; then
        [ -z "${PIM_CAMERA_TEST_MONITOR_RELOAD_TRACE:-}" ] || printf 'config-reload\n' >> "$PIM_CAMERA_TEST_MONITOR_RELOAD_TRACE"
        return 0
    fi
    GetConfig
    apply_storage_mode_overrides
}

# 루프 끝 대기(cam_monitor_wait)가 보는 pending 경로와 대기 pid 파일. 실행 중에는 바뀌지 않는다.
pending_path=$(_cr_pending_file)
monitor_wait_path=$(_cr_monitor_wait_file)
while :
do

    check_num=0
    file_cnt=0

    request_rc=0
    pending_before=0
    [ ! -f "$pending_path" ] || pending_before=1
    cam_monitor_control_iteration cam_monitor_reload_config || request_rc=$?
    case "$request_rc" in
        0) [ "$PIM_CAMERA_MONITOR_DID_WORK" -eq 0 ] || timer=0 ;;
        1) ;;
        *)
            logger -p local0.err "[$KEY][$tag:$LINENO] pending camera request failed type=$PIM_CAMERA_MONITOR_WORK_TYPE rc=$request_rc"
            [ "${PIM_CAMERA_TEST_MONITOR_ONCE:-0}" != 1 ] || exit "$request_rc"
            sleep 2
            continue
            ;;
    esac

    [ "$PIM_CAMERA_MONITOR_STOPPING" -eq 0 ] || break
    liveness_rc=$PIM_CAMERA_MONITOR_LIVENESS_RC
    if [ "$liveness_rc" -ne 0 ]; then
        [ "$liveness_rc" -eq 75 ] || logger -p local0.err "[$KEY][$tag:$LINENO] liveness tick failed rc=$liveness_rc"
    fi
    [ "${PIM_CAMERA_TEST_MONITOR_ONCE:-0}" != 1 ] || exit "$liveness_rc"

    if ! cam_validate_runtime "$PIM_CAMERA_RUNTIME_JSON"; then
        logger -p local0.err "[$KEY][$tag:$LINENO] CONFIG_INVALID: runtime validation failed"
        if ! cam_mark_degraded CONFIG_INVALID config false; then
            logger -p local0.emerg "[$KEY][$tag:$LINENO] failed to persist CONFIG_INVALID"
            exit 70
        fi
        sleep 2
        continue
    fi

    if [ -f /tmp/init_cam_flag ] || [ -f /tmp/restart_flag ]; then
        sleep 5
        timer=0
        continue
    fi

    # file_check_reboot 가 꺼진 채 복구 실패로 DEGRADED 에 머물면 주기적으로 하드 리셋을 다시 낸다(#192).
    maybe_retry_degraded || :

    if [ -f /tmp/kill_flag ]; then
        logger -p local0.notice "[$KEY][$tag:$LINENO] kill_flag set"
        rm /tmp/kill_flag
        cat /dev/null > $FILE_
        timer=0
    fi

    # Disconnect handling: periodically re-init modules so that when cameras reconnect
    # we can resume normal file checks. No reboot in disconnect state.
    if maybe_init_cam_on_disconnect; then
        timer=0
        sleep 5
        continue
    fi

    cam_state_init

    if [ -f "$RECOVER_REQ_INIT_CAM" ]; then
        cam_disconnect_flag=$(get_cam_disconnect_flag)
        drv_disc_now=$(read_driver_disconnect)
        if (( cam_disconnect_flag == 0 )) && (( drv_disc_now == 0 )); then
            rm -f "$RECOVER_REQ_INIT_CAM"
        elif [ "$drv_disc_now" -ne 0 ]; then
            logger -p local0.notice "[$KEY][$tag:$LINENO] skip recover_req init_cam: driver disconnect(0x$(printf '%x' $drv_disc_now))"
            rm -f "$RECOVER_REQ_INIT_CAM"
        else
            logger -p local0.error "[$KEY][$tag:$LINENO] request module_reload because recover request"
            rm -f "$RECOVER_REQ_INIT_CAM"
            cam_submit_internal_action module_reload "legacy recover request"
            timer=0
            sleep 5
            continue
        fi
    fi

    # Driver load failure: request serialized module recovery, then reboot fallback.
    if ! modules_loaded; then
        cam_disconnect_flag=$(get_cam_disconnect_flag)
        logger -p local0.error "[$KEY][$tag:$LINENO] driver module not loaded (max9296/imx8_media_dev)"
        echo "NG" > $FILE_CHECK
        if (( cam_disconnect_flag == 0x0 )) && ladder_on_hold "driver load failure"; then
            :   # 쉬는 중에는 세지도 요청하지도 않는다(ladder_on_hold 가 남긴다)
        elif (( cam_disconnect_flag == 0x0 )); then
            ((retry_boot++))
            retry_total=$(($retry+$retry_boot))
            if [ "$retry_total" -le 5 ]; then
                logger -p local0.error "[$KEY][$tag:$LINENO] request module_reload because driver load fail (retry=$retry boot=$retry_boot total=$retry_total)"
                cam_submit_internal_action module_reload "driver load failure"
            else
                logger -p local0.error "[$KEY][$tag:$LINENO] retry_total $retry_total is over (driver load fail)"
                if [[ "$file_chk_reboot" == *"$ENABLE_VAL"* ]]; then
                    logger -p local0.emerg "[$KEY][$tag:$LINENO] request reboot_fallback because driver load fail (retry=$retry boot=$retry_boot total=$retry_total)"
                    cam_submit_internal_action reboot_fallback "driver load failure exhausted"
                else
                    logger -p local0.notice "[$KEY][$tag:$LINENO] retry count reset because file_check_reboot is not true"
                    retry=0
                    retry_boot=0
                    retry_total=0
                    ladder_hard_reset_sent=0
                    ladder_hold_start
                fi
            fi
        else
            logger -p local0.err "[$KEY][$tag:$LINENO] no retry/reboot because cam is disconnect($cam_disconnect_flag)"
        fi
        timer=0
        sleep 5
        continue
    fi

    if [[ "$time_rec_en" != *"$ENABLE_VAL"* ]]; then
        sleep 5
        continue
    fi

    if [[ "$cap_en" == *"$ENABLE_VAL"* && "$cap_record_en" != *"$ENABLE_VAL"* ]]; then
        sleep 5
        continue
    fi

    if [[ "$csi1_en" -eq 0 ]] && [[ "$csi2_en" -eq 0 ]]; then
        sleep 5
        continue
    fi

    # === 이벤트 기반: 완료된 세션 처리 (최적화: all_done 파일 존재 시만 호출) ===
    if compgen -G '/tmp/session_*.all_done' > /dev/null 2>&1; then
        ProcessCompletedSessions
    fi

    #if [ -e "$FILE_" ]; then
    startTime=""
    { read -r -N 4096 startTime < "$FILE_"; } 2>/dev/null; startTime=${startTime//$'\n'/}
    #startTime=$(cat "$FILE_" 2>/dev/null | tr -d '\n' | sed 's/:[0-9][0-9]$/:00/')
	if [ -n "$startTime"  ]; then
        timer=0
        start_f=1
		curTimeEpoch=$(date "+%s")
		startTimeEpoch=$(date -d "$startTime" "+%s")
		diffEpoch=$(echo "$curTimeEpoch - $startTimeEpoch" |bc)
        #logger -p local0.info "[$KEY][$tag:$LINENO] start_video_time_:$startTime, cur_time:$(date '+%Y%m%d %H:%M:%S'), diff:$diffEpoch"
		if [ "$diffEpoch" -ge "$file_check_delay" ] && file_check_startup_hold "$startTime"; then
            # 재기동 직후라 이 세션은 판정하지 않는다(#190). 마커와 세션 파일만 비워 다음 세션에서 다시 본다.
			cat /dev/null > $FILE_
            cat /dev/null > "$SESSION_FILE_" 2>/dev/null
		elif [ "$diffEpoch" -ge "$file_check_delay" ]; then
            logger -p local0.info "[$KEY][$tag:$LINENO] start_video_time_:$startTime, cur_time:$(date '+%Y%m%d %H:%M:%S'), diff:$diffEpoch"
            #timer=0
			cat /dev/null > $FILE_
            # gstApp 이 파일명에 쓴 세션(분)을 우선 사용한다. 첫 fragment 가 분 경계
            # 직전에 열리면 파일명은 다음 분으로 올림되어 벽시계 분과 어긋난다.
            # 세션 파일이 없거나(구버전 바이너리) 형식이 어긋나면 기존 방식으로 폴백.
            session_id=$(cat "$SESSION_FILE_" 2>/dev/null | tr -d '\n')
            cat /dev/null > "$SESSION_FILE_" 2>/dev/null
            # gstApp 이 이 세션의 조각을 열었다. 최종 경로 정체 감시가 이 신호로 감시를 건다(#247).
            [ -z "$session_id" ] || FinalWatchNoteSession
            if [[ "$session_id" =~ ^[0-9]{8}_[0-9]{4}$ ]]; then
                datetime=${session_id}00
                datetime_=$session_id
            else
                datetime=$(date -d "$startTime" "+%Y%m%d_%H%M%S")
                datetime_=$(date -d "$startTime" "+%Y%m%d_%H%M")
            fi
            drv_disc=$(read_driver_disconnect)
            enabled_chs=()
            disconnect_chs=()
            checked_chs=()
            missing_chs=()
            srt_status="disabled"
            [[ "$cam_ch0" == *"$ENABLE_VAL"* ]] && enabled_chs+=("ch0")
            [[ "$cam_ch1" == *"$ENABLE_VAL"* ]] && enabled_chs+=("ch1")
            [[ "$cam_ch2" == *"$ENABLE_VAL"* ]] && enabled_chs+=("ch2")
            [[ "$cam_ch3" == *"$ENABLE_VAL"* ]] && enabled_chs+=("ch3")
            [ $(( (drv_disc >> 0) & 1 )) -eq 1 ] && disconnect_chs+=("ch0")
            [ $(( (drv_disc >> 1) & 1 )) -eq 1 ] && disconnect_chs+=("ch1")
            [ $(( (drv_disc >> 2) & 1 )) -eq 1 ] && disconnect_chs+=("ch2")
            [ $(( (drv_disc >> 3) & 1 )) -eq 1 ] && disconnect_chs+=("ch3")

            if [[ "$cam_ch0" == *"$ENABLE_VAL"* ]] && [ $(( (drv_disc >> 0) & 1 )) -eq 0 ]; then
                ((check_num++))
                checked_chs+=("ch0")
                if [ -f "${tmp_path}/${vhl_name}_${datetime}-ch0.${muxer}" ]; then
                    logger -p local0.debug "[$KEY][$tag:$LINENO] ${tmp_path}/${vhl_name}_${datetime}-ch0.${muxer} exist"
                    ((file_cnt++))
                elif compgen -G "${tmp_path}/*${vhl_name}_${datetime_}*ch0*" > /dev/null; then
                    logger -p local0.debug "[$KEY][$tag:$LINENO] ${tmp_path}/*${vhl_name}_${datetime_}*ch0* exist"
                    ((file_cnt++))
                else
                    missing_chs+=("ch0")
                fi
            fi


            if [[ "$cam_ch1" == *"$ENABLE_VAL"* ]] && [ $(( (drv_disc >> 1) & 1 )) -eq 0 ]; then
                ((check_num++))
                checked_chs+=("ch1")
                if [ -f "${tmp_path}/${vhl_name}_${datetime}-ch1.${muxer}" ]; then
                    logger -p local0.debug "[$KEY][$tag:$LINENO] ${tmp_path}/${vhl_name}_${datetime}-ch1.${muxer} exist"
                    ((file_cnt++))
                elif compgen -G "${tmp_path}/*${vhl_name}_${datetime_}*ch1*" > /dev/null; then
                    logger -p local0.debug "[$KEY][$tag:$LINENO] ${tmp_path}/*${vhl_name}_${datetime_}*ch1* exist"
                    ((file_cnt++))
                else
                    missing_chs+=("ch1")
                fi
            fi

            if [[ "$cam_ch2" == *"$ENABLE_VAL"* ]] && [ $(( (drv_disc >> 2) & 1 )) -eq 0 ]; then
                ((check_num++))
                checked_chs+=("ch2")
                if [ -f "${tmp_path}/${vhl_name}_${datetime}-ch2.${muxer}" ]; then
                    logger -p local0.debug "[$KEY][$tag:$LINENO] ${tmp_path}/${vhl_name}_${datetime}-ch2.${muxer} exist"
                    ((file_cnt++))
                elif compgen -G "${tmp_path}/*${vhl_name}_${datetime_}*ch2*" > /dev/null; then
                    logger -p local0.debug "[$KEY][$tag:$LINENO] ${tmp_path}/*${vhl_name}_${datetime_}*ch2* exist"
                    ((file_cnt++))
                else
                    missing_chs+=("ch2")
                fi
            fi

            if [[ "$cam_ch3" == *"$ENABLE_VAL"* ]] && [ $(( (drv_disc >> 3) & 1 )) -eq 0 ]; then
                ((check_num++))
                checked_chs+=("ch3")
                if [ -f "${tmp_path}/${vhl_name}_${datetime}-ch3.${muxer}" ]; then
                    logger -p local0.debug "[$KEY][$tag:$LINENO] ${tmp_path}/${vhl_name}_${datetime}-ch3.${muxer} exist"
                    ((file_cnt++))
                elif compgen -G "${tmp_path}/*${vhl_name}_${datetime_}*ch3*" > /dev/null; then
                    logger -p local0.debug "[$KEY][$tag:$LINENO] ${tmp_path}/*${vhl_name}_${datetime_}*ch3* exist"
                    ((file_cnt++))
                else
                    missing_chs+=("ch3")
                fi
            fi

            if [[ "$srt_en" == *"$ENABLE_VAL"* ]]; then
                ((check_num++))
                if compgen -G "${tmp_path}/*${vhl_name}_${datetime_}*data.srt*" > /dev/null; then
                    logger -p local0.debug "[$KEY][$tag:$LINENO] ${tmp_path}/*${vhl_name}_${datetime_}*data.srt* exist"
                    ((file_cnt++))
                    srt_status="ok"
                else
                    srt_status="miss"
                fi
            fi

            # === 기존 1분 이동 로직: .part 기반 로직으로 대체됨 ===
            # if [ "$mnt_path" != "$tmp_path" ]; then
            #     if [ -f /dev/shm/sd_mount_flag ] && grep -qE '^(1|2)$' /dev/shm/sd_mount_flag; then
            #         timestamp=$(date -d '1 min ago' '+%Y%m%d_%H%M')
            #         cmd="mv ${tmp_path}/*${vhl_name}_${timestamp}* ${mnt_path}/ 2>/dev/null"
            #         logger -p local0.notice "[$KEY][$tag:$LINENO] $cmd"
            #         eval "$cmd"
            #         if [ "$rec_min" -gt 1 ]; then
            #             timestamp=$(date -d "${rec_min} min ago" '+%Y%m%d_%H%M')
            #             cmd="mv ${tmp_path}/*${vhl_name}_${timestamp}* ${mnt_path}/ 2>/dev/null"
            #             logger -p local0.notice "[$KEY][$tag:$LINENO] $cmd"
            #             eval "$cmd"
            #         fi
            #     else
            #         logger -p local0.err "[$KEY][$tag:$LINENO] sd mount err...dont move ${tmp_path} to ${mnt_path}"
            #     fi
            # fi
            sync
            en_str=$(IFS=,; echo "${enabled_chs[*]}")
            disc_str=$(IFS=,; echo "${disconnect_chs[*]}")
            chk_str=$(IFS=,; echo "${checked_chs[*]}")
            miss_str=$(IFS=,; echo "${missing_chs[*]}")
			logger -p local0.debug "[$KEY][$tag:$LINENO] check_num:$check_num cnt:$file_cnt"
			if [ "$check_num" -ne "$file_cnt" ]; then
                logger -p local0.error "[$KEY][$tag:$LINENO] ${muxer},srt file chk fail: en=[${en_str}] disc=[${disc_str}] chk=[${chk_str}] miss=[${miss_str}] srt=[${srt_status}] (retry=$retry boot=$retry_boot total=$retry_total)"
                start_f=0
                echo "NG" > $FILE_CHECK
                cam_disconnect_flag=$(get_cam_disconnect_flag)
                if (( cam_disconnect_flag == 0x0 )) && ladder_on_hold "file check failure"; then
                    # 쉬는 중에는 세지도 요청하지도 않는다(ladder_on_hold 가 남긴다). prepare 실패로 채널이 빠진 채
                    # 뜬 앱도 예외가 아니다. 쉰 뒤에 사다리가 다룬다. 예외를 두었던 판에서는 쉬는 중의 재적재가
                    # 횟수를 올려 둔 채 대기가 이어져, 대기 직후 시작 마커 사다리가 그 횟수를 한계 초과로 봤다
                    # (.6 2026-11-24 실측: 3주기 모두 module_reload 만 나갔다).
                    :
                elif (( cam_disconnect_flag == 0x0 )); then
                    ladder_isp_evidence_log "file check failure"
                    ((retry++))
                    retry_total=$(($retry+$retry_boot))
                    file_check_partial_floor "${missing_chs[@]}"
                    # 단계표는 시작 마커 사다리와 같다(재시작 2, 재적재 3, 하드 리셋 4, 5 부터 포기). 두 사다리는
                    # retry_total 을 함께 쓰므로, 표가 같아야 실패가 섞여도 같은 횟수에서 같은 요청이 나간다(#192).
                    if [ "$retry_total" -le 2 ]; then
                        logger -p local0.error  "[$KEY][$tag:$LINENO] request gstapp_restart (retry=$retry boot=$retry_boot total=$retry_total, next: module_reload at total>2)"
                        cam_submit_internal_action gstapp_restart "file check failure"
                    elif [ "$retry_total" -le 3 ]; then
                        logger -p local0.error  "[$KEY][$tag:$LINENO] request module_reload (retry=$retry boot=$retry_boot total=$retry_total, next: camera_hard_reset at total>3)"
                        cam_submit_internal_action module_reload "file check failure"
                    elif [ "$retry_total" -le 4 ]; then
                        # 이 사다리만 이어질 때, 모듈 재적재가 성공으로 끝나도 증상이 남으면 같은 동작을 되풀이하지 않고
                        # CSI·ISI 까지 다시 묶는다(#192). 하드 리셋이 실패하면 실행기가 같은 요청 안에서 재부팅으로 넘어간다.
                        # file_chk_reboot 가 꺼져 있으면 넘어가지 않는다 — 요청이 FAILED 로 끝나고 owner 가 DEGRADED 가 된다
                        # (GetConfig_ 의 PIM_CAMERA_AUTO_REBOOT). 그 뒤로는 maybe_retry_degraded 가 주기적으로 다시 낸다.
                        logger -p local0.error  "[$KEY][$tag:$LINENO] request camera_hard_reset (retry=$retry boot=$retry_boot total=$retry_total, next: reboot fallback at total>4 if file_chk_reboot=$file_chk_reboot)"
                        ladder_hard_reset_sent=1
                        cam_submit_internal_action camera_hard_reset "file check failure"
                    elif [ "$ladder_hard_reset_sent" -eq 0 ]; then
                        # 한계를 넘었지만 이번 주기에 사다리가 하드 리셋을 낸 적이 없다. 드라이버 미적재 사다리도 이
                        # 횟수를 올리는데 5 까지 module_reload 만 내므로, 그 실패가 섞이면 하드 리셋 자리(4)를 건너뛴다.
                        # 포기하기 전에 한 번 낸다(#192). 횟수는 그대로 두므로 다음 실패는 포기로 간다.
                        logger -p local0.error  "[$KEY][$tag:$LINENO] request camera_hard_reset before giving up (retry=$retry boot=$retry_boot total=$retry_total): none requested in this cycle"
                        ladder_hard_reset_sent=1
                        cam_submit_internal_action camera_hard_reset "file check failure"
                    else
                        logger -p local0.error "[$KEY][$tag:$LINENO] retry total $retry_total is over"
                        if [[ "$file_chk_reboot" == *"$ENABLE_VAL"* ]]; then
                            logger -p local0.emerg "[$KEY][$tag:$LINENO] request reboot_fallback because file check fail (retry=$retry boot=$retry_boot total=$retry_total)"
                            cam_submit_internal_action reboot_fallback "file check failure exhausted"
                        else
                            logger -p local0.notice "[$KEY][$tag:$LINENO] retry count reset because file_check_reboot is not true"
                            retry=0
                            retry_boot=0
                            retry_total=0
                            ladder_hard_reset_sent=0
                            ladder_hold_start
                        fi
                    fi
                else
                    drv_disc_now=$(read_driver_disconnect)
                    if [ "$drv_disc_now" -ne 0 ]; then
                        logger -p local0.notice "[$KEY][$tag:$LINENO] skip init_cam: driver disconnect(0x$(printf '%x' $drv_disc_now)), file check fail expected"
                    else
                        logger -p local0.err  "[$KEY][$tag:$LINENO] cam disconnect($cam_disconnect_flag): request module_reload"
                        # periodic init_cam 간격 추적을 위해 last_init 갱신
                        now_ts=$(date +%s)
                        first_seen_val=$(cat "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null | awk -F',' '{print $1}')
                        [[ ! "$first_seen_val" =~ ^[0-9]+$ ]] && first_seen_val=$now_ts
                        printf "%s,%s" "$first_seen_val" "$now_ts" > "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null
                        cam_submit_internal_action module_reload "disconnect file check failure"
                    fi
                fi
			else
				logger -p local0.info "[$KEY][$tag:$LINENO] ${muxer},srt file chk ok: en=[${en_str}] disc=[${disc_str}] chk=[${chk_str}] srt=[${srt_status}]"
				retry=0
                retry_boot=0
                retry_total=0
                ladder_hard_reset_sent=0
                echo "OK" > $FILE_CHECK
			fi
		fi
    else
        if [ "$timer" -ge $((rec_time+file_check_delay)) ]; then
            logger -p local0.error "[$KEY][$tag:$LINENO start_f init beacause file not create"
            start_f=0
        fi
    fi

    if [ "$start_f" -eq 0 ]; then
        if [ "$timer" -ge "$rst_time" ]; then 
            # 마커가 비었다는 것이 조건이므로 $startTime 은 항상 빈 값이다(1418 참조).
            # 빈 값을 찍어 봐야 정보가 없으니, 대신 무엇이 관측됐는지를 남긴다.
            # 이 브랜치는 세션 마커를 쓰는 gstApp 바이너리를 함께 담고 있으므로
            # session 값이 실제로 채워진다(master 에는 그 바이너리가 없어 뺐다).
            session_now=$(cat "$SESSION_FILE_" 2>/dev/null | tr -d '\n')
            logger -p local0.error "[$KEY][$tag:$LINENO] $app no start marker: $(startup_fail_detail) marker=$FILE_(empty) session=[${session_now:-none}] timer=${timer}s >= rst_time=${rst_time}s (csi1_en=$csi1_en csi2_en=$csi2_en)"
            timer=0
            start_f=0
            if [ "$csi1_en" -eq 0 ] && [ "$csi2_en" -eq 0 ]; then
                logger -p local0.error "[$KEY][$tag:$LINENO] all channel disabled at $FILE_JSON"
                continue;
            fi

            echo "NG" > $FILE_CHECK
            cam_disconnect_flag=$(get_cam_disconnect_flag)
            marker_disc=1
            if ! start_marker_disconnect_path "$cam_disconnect_flag"; then marker_disc=0; fi
            if [ "$marker_disc" -eq 0 ] && ladder_on_hold "gstapp start marker missing"; then
                :   # 쉬는 중에는 세지도 요청하지도 않는다(ladder_on_hold 가 남긴다)
            elif [ "$marker_disc" -eq 0 ]; then
                ladder_isp_evidence_log "gstapp start marker missing"
                ((retry_boot++))
                retry_total=$(($retry+$retry_boot))
                if [ "$retry_total" -le 2 ]; then
                    # 카운터만 찍으면 지금이 사다리의 어디인지 알 수 없다. 다음 단계를
                    # 같이 남겨 재부팅이 임박했는지 로그만으로 보이게 한다.
                    logger -p local0.error  "[$KEY][$tag:$LINENO] request gstapp_restart (retry=$retry boot=$retry_boot total=$retry_total, next: module_reload at total>2)"
                    cam_submit_internal_action gstapp_restart "gstapp start marker missing"
                elif [ "$retry_total" -le 3 ]; then
                    logger -p local0.error  "[$KEY][$tag:$LINENO] request module_reload (retry=$retry boot=$retry_boot total=$retry_total, next: camera_hard_reset at total>3)"
                    cam_submit_internal_action module_reload "gstapp start marker missing"
                elif [ "$retry_total" -le 4 ]; then
                    # 파일 검사 사다리와 같은 자리다(#192). 두 사다리는 단계표가 같고 retry_total 을 함께 쓴다.
                    # 드라이버 미적재 사다리의 실패가 섞여 이 자리를 건너뛴 채 한계를 넘으면 아래 분기가 포기하기
                    # 전에 하드 리셋을 한 번 낸다.
                    logger -p local0.error  "[$KEY][$tag:$LINENO] request camera_hard_reset (retry=$retry boot=$retry_boot total=$retry_total, next: reboot fallback at total>4 if file_chk_reboot=$file_chk_reboot)"
                    ladder_hard_reset_sent=1
                    cam_submit_internal_action camera_hard_reset "gstapp start marker missing"
                elif [ "$ladder_hard_reset_sent" -eq 0 ]; then
                    # 파일 검사 사다리의 같은 분기와 같다.
                    logger -p local0.error  "[$KEY][$tag:$LINENO] request camera_hard_reset before giving up (retry=$retry boot=$retry_boot total=$retry_total): none requested in this cycle"
                    ladder_hard_reset_sent=1
                    cam_submit_internal_action camera_hard_reset "gstapp start marker missing"
                else
                    logger -p local0.error "[$KEY][$tag:$LINENO] retry_total $retry_total is over"
                    if [[ "$file_chk_reboot" == *"$ENABLE_VAL"* ]]; then
                        logger -p local0.emerg "[$KEY][$tag:$LINENO] request reboot_fallback because no start marker (retry=$retry boot=$retry_boot total=$retry_total)"
                        cam_submit_internal_action reboot_fallback "gstapp start marker missing exhausted"
                    else
                        logger -p local0.notice "[$KEY][$tag:$LINENO] retry count reset because file_check_reboot is not true"
                        retry=0
                        retry_boot=0
                        retry_total=0
                        ladder_hard_reset_sent=0
                        ladder_hold_start
                    fi
                fi
            else
                # 플래그 0 으로 여기 왔다면 앱이 죽은 채 열린 episode 때문이다(#213). 로그에 사유를 남긴다.
                disc_note=""
                (( cam_disconnect_flag != 0 )) || disc_note=" episode=open(app absent)"
                drv_disc=$(read_driver_disconnect)
                if (( drv_disc != 0 )); then
                    logger -p local0.notice "[$KEY][$tag:$LINENO] cam disconnect($cam_disconnect_flag)$disc_note drv_disc=$drv_disc: skip init_cam (periodic handles recovery)"
                else
                    logger -p local0.err  "[$KEY][$tag:$LINENO] cam disconnect($cam_disconnect_flag)$disc_note: request module_reload"
                    # periodic init_cam 간격 추적을 위해 last_init 갱신
                    now_ts=$(date +%s)
                    first_seen_val=$(cat "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null | awk -F',' '{print $1}')
                    [[ ! "$first_seen_val" =~ ^[0-9]+$ ]] && first_seen_val=$now_ts
                    printf "%s,%s" "$first_seen_val" "$now_ts" > "$DISCONNECT_INIT_CAM_STATE_FILE" 2>/dev/null
                    cam_submit_internal_action module_reload "disconnect startup failure"
                fi
            fi
	    fi
    fi

    # === 주기적 정리 작업 (60초마다) ===
    if [ $((timer % 60)) -eq 0 ]; then
        # IMPORTANT: Do NOT reload JSON while running.
        # We only apply runtime overrides based on SD state (OK/BAD) and flags.
        apply_storage_mode_overrides
        mkdir -p "$tmp_path" "$sd_tmp_path" "$final_path" 2>/dev/null
        CleanupStalePartFiles
        CleanupOrphanMarkers
        CheckDiskSpace
        CheckFinalArrival
    fi

    # 새 요청이 오면 대기를 끊는다(cam_monitor_iteration_wait). 일찍 끊긴 반복은 timer 를 늘리지 않는다.
    if ! cam_monitor_iteration_wait "$pending_path" "$pending_before" "$request_rc" "${PIM_CAMERA_MONITOR_WORK_TYPE:-}" "$monitor_wait_path"; then
        ((timer+=2))
    fi
    #GetConfig
    #logger -p local0.notice "[$KEY][$tag:$LINENO] timer:$timer"
done

logger -p local0.notice "[$KEY][$tag:$LINENO] cam-operate stop"
