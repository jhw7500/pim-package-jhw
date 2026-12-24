#!/bin/bash
# shellcheck disable=SC2034  # step() 이 세우는 이름은 대상 스크립트에서 잘라낸 블록이 읽는다
# chk_cam_operate.sh 본문 루프의 두 사다리(파일 검사, 시작 마커)가 실패 횟수마다 내는 요청 검증 (#192)
# 사용법: bash test/cam_link/monitor_ladder_test.sh
#
# 배경: 두 사다리는 gstapp_restart 뒤 module_reload 를 두 번 내고 재부팅으로 갔다. module_reload 의 성공
# 판정은 장치 노드와 프로세스만 보고 프레임 흐름은 보지 않으므로, 프레임이 나오지 않는 정지에서는 같은
# 동작을 되풀이할 뿐이다. 두 번째 module_reload 자리를 camera_hard_reset 으로 바꿨다. 그 뒤 파일 검사
# 사다리의 gstapp_restart 를 한 번 줄여 두 사다리의 단계표를 같게 했다(재시작 2, 재적재 3, 하드 리셋 4,
# 5 부터 포기). 파일 검사만 이어질 때의 재부팅 요청은 6번째에서 5번째 실패로 당겨졌다. 두 사다리는
# retry_total 을 함께 쓰므로, 단계표가 같으면 어느 검사가 실패하든 같은 횟수에서 같은 요청이 나간다.
#
# 두 사다리는 함수가 아니라 본문 루프 안의 if 블록이다. 블록을 원문 그대로 잘라 retry_total 을 올려 가며
# 실행하고 cam_submit_internal_action 이 받은 요청을 모은다. 최종 경로 정체 사다리는
# test/camera_health/final_stall_watch_test.sh 가 본다.
#
# MONITOR_LADDER_DAEMON=<경로> 로 다른 사본을 시험할 수 있다. 변경 전 스크립트는 단계표가 달라 실패한다:
#   git show origin/master:dist/pim/opt/pim/bin/chk_cam_operate.sh > /tmp/chk_old.sh
#   MONITOR_LADDER_DAEMON=/tmp/chk_old.sh bash test/cam_link/monitor_ladder_test.sh
source "$(dirname "$0")/lib.sh"

CHK=${MONITOR_LADDER_DAEMON:-$PIM_BIN/chk_cam_operate.sh}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# 블록 하나를 잘라낸다. $1=블록 첫 줄(들여쓰기를 뺀 원문)  $2=출력 파일  $3=원본(기본값은 대상 스크립트)
# 첫 줄은 원본에 한 번만 나와야 하고, 같은 들여쓰기의 fi 까지가 블록이다.
extract_block() {
    local first=$1 out=$2 src=${3:-$CHK} n
    n=$(awk -v f="$first" '{ l = $0; sub(/^[ \t]+/, "", l) } l == f { c++ } END { print c + 0 }' "$src")
    [ "$n" -eq 1 ] || { echo "블록 첫 줄이 ${n}번 나온다: $first ($src)" >&2; return 1; }
    awk -v f="$first" '
        !p { l = $0; sub(/^[ \t]+/, "", l); if (l == f) { p = 1; ind = substr($0, 1, length($0) - length(l)) } }
        p  { print }
        p && $0 == ind "fi" { exit }
    ' "$src" > "$out"
    if [ "$(tail -n 1 "$out" | tr -d ' \t')" != "fi" ] || ! bash -n "$out"; then
        echo "블록 추출 불완전: $first ($src)" >&2
        return 1
    fi
}

# 사다리 본체(횟수 비교로 시작하는 if 블록)를 잘라낸다. $1=사다리를 감싼 분기 블록  $2=출력 파일
# 두 사다리는 단계표가 같아 본체의 첫 줄도 같다. 스크립트 전체에서는 첫 줄로 고를 수 없으므로, 사유 문자열로
# 하나뿐인 바깥 분기를 먼저 자르고 그 안에서 꺼낸다. 첫 줄의 숫자는 정하지 않는다 - 단계표가 다른 사본도
# 잘라내 아래 대조에서 실제 요청으로 드러나게 한다.
extract_ladder() {
    local gate=$1 out=$2 first
    first=$(sed -E 's/^[ \t]+//' "$gate" | grep -E '^if \[ "\$retry_total" -le [0-9]+ \]; then$')
    [ "$(printf '%s\n' "$first" | grep -c .)" -eq 1 ] || { echo "사다리 첫 줄을 하나로 정하지 못했다 ($gate): $first" >&2; return 1; }
    extract_block "$first" "$out" "$gate"
}

# 블록을 한 번 실행한다. $1=블록 파일  $2=retry_total  $3=file_chk_reboot
# $4=이번 주기에 사다리가 하드 리셋을 이미 냈으면 1(기본값 - 사다리 하나만 이어지면 한계를 넘기 전에 낸다)
# 출력: "<요청>|<사유> <실행 뒤 retry_total>". 요청이 없으면 요청 자리는 "-" 다. 블록이 사다리 대기를
# 시작했으면(ladder_hold_start) 끝에 " hold" 가 붙는다. SHOW_SENT=1 이면 실행 뒤의 표시 값을 덧붙인다.
step() {
    (
        KEY=test tag=test ENABLE_VAL=true
        retry=$2 retry_boot=0 retry_total=$2 file_chk_reboot=$3 req= hold=
        ladder_hard_reset_sent=${4:-1}
        logger() { :; }
        cam_submit_internal_action() { req="${req:+$req,}$1|$2"; }
        ladder_hold_start() { hold=1; }
        # shellcheck disable=SC1090  # 대상 스크립트에서 잘라낸 블록이다
        source "$1"
        printf '%s %s%s%s\n' "${req:--}" "$retry_total" "${hold:+ hold}" "${SHOW_SENT:+ sent=$ladder_hard_reset_sent}"
    )
}

# retry_total 을 1 부터 $2 까지 올려 가며 요청 이름만 이어 붙인다. $3=file_chk_reboot
walk() {
    local block=$1 upto=$2 reboot=$3 n out=()
    for ((n = 1; n <= upto; n++)); do
        out+=("$(step "$block" "$n" "$reboot" | cut -d'|' -f1 | cut -d' ' -f1)")
    done
    echo "${out[*]}"
}

# 사다리를 감싼 분기(쉬는 중 / 사다리 / 끊김)와 그 안의 사다리 본체를 잘라 둔다.
extract_block 'if (( cam_disconnect_flag == 0x0 )) && ladder_on_hold "file check failure"; then' "$WORK/file_gate.sh" || exit 1
extract_block 'if [ "$marker_disc" -eq 0 ] && ladder_on_hold "gstapp start marker missing"; then' "$WORK/marker_gate.sh" || exit 1
extract_ladder "$WORK/file_gate.sh" "$WORK/file.sh" || exit 1
extract_ladder "$WORK/marker_gate.sh" "$WORK/marker.sh" || exit 1

echo "=== 파일 검사 사다리 ==="
t_eq "횟수 1~6 의 요청" "$(walk "$WORK/file.sh" 6 true)" \
    "gstapp_restart gstapp_restart module_reload camera_hard_reset reboot_fallback reboot_fallback"
t_eq "하드 리셋 요청의 사유와 횟수" "$(step "$WORK/file.sh" 4 true)" "camera_hard_reset|file check failure 4"
# PARTIAL 월반(file_check_partial_floor)이 올려 두는 하한 3 은 module_reload 단계여야 한다.
t_eq "월반 하한 3 은 module_reload" "$(step "$WORK/file.sh" 3 true)" "module_reload|file check failure 3"
t_eq "file_check_reboot 가 꺼져도 하드 리셋까지 간다" "$(walk "$WORK/file.sh" 4 false)" \
    "gstapp_restart gstapp_restart module_reload camera_hard_reset"
t_eq "꺼져 있으면 그다음은 요청 없이 횟수를 0 으로 하고 쉰다" "$(step "$WORK/file.sh" 5 false)" "- 0 hold"
t_eq "켜져 있으면 쉬지 않고 재부팅을 요청한다" "$(step "$WORK/file.sh" 5 true)" "reboot_fallback|file check failure exhausted 5"
# 드라이버 미적재 사다리도 이 횟수를 올리는데 5 까지 module_reload 만 낸다. 그 실패가 섞이면 하드 리셋 자리(4)를
# 건너뛴 채 한계를 넘을 수 있다. 그때는 포기하기 전에 하드 리셋을 한 번 낸다(#192). 횟수는 그대로라 다음
# 실패는 포기로 간다.
t_eq "한계를 넘었는데 낸 적이 없으면 재부팅 대신 하드 리셋" "$(SHOW_SENT=1 step "$WORK/file.sh" 5 true 0)" "camera_hard_reset|file check failure 5 sent=1"
t_eq "꺼진 설정도 쉬기 전에 하드 리셋" "$(SHOW_SENT=1 step "$WORK/file.sh" 5 false 0)" "camera_hard_reset|file check failure 5 sent=1"
t_eq "자리 하드 리셋(4)이 표시를 세운다" "$(SHOW_SENT=1 step "$WORK/file.sh" 4 true 0)" "camera_hard_reset|file check failure 4 sent=1"
t_eq "꺼진 설정의 초기화가 표시를 내린다" "$(SHOW_SENT=1 step "$WORK/file.sh" 5 false 1)" "- 0 hold sent=0"

echo "=== 시작 마커 사다리 ==="
t_eq "횟수 1~6 의 요청" "$(walk "$WORK/marker.sh" 6 true)" \
    "gstapp_restart gstapp_restart module_reload camera_hard_reset reboot_fallback reboot_fallback"
t_eq "하드 리셋 요청의 사유와 횟수" "$(step "$WORK/marker.sh" 4 true)" "camera_hard_reset|gstapp start marker missing 4"
t_eq "file_check_reboot 가 꺼져도 하드 리셋까지 간다" "$(walk "$WORK/marker.sh" 4 false)" \
    "gstapp_restart gstapp_restart module_reload camera_hard_reset"
t_eq "꺼져 있으면 그다음은 요청 없이 횟수를 0 으로 하고 쉰다" "$(step "$WORK/marker.sh" 5 false)" "- 0 hold"
t_eq "켜져 있으면 쉬지 않고 재부팅을 요청한다" "$(step "$WORK/marker.sh" 5 true)" "reboot_fallback|gstapp start marker missing exhausted 5"
t_eq "한계를 넘었는데 낸 적이 없으면 재부팅 대신 하드 리셋" "$(SHOW_SENT=1 step "$WORK/marker.sh" 5 true 0)" "camera_hard_reset|gstapp start marker missing 5 sent=1"
t_eq "꺼진 설정도 쉬기 전에 하드 리셋" "$(SHOW_SENT=1 step "$WORK/marker.sh" 5 false 0)" "camera_hard_reset|gstapp start marker missing 5 sent=1"
t_eq "자리 하드 리셋(4)이 표시를 세운다" "$(SHOW_SENT=1 step "$WORK/marker.sh" 4 true 0)" "camera_hard_reset|gstapp start marker missing 4 sent=1"
t_eq "꺼진 설정의 초기화가 표시를 내린다" "$(SHOW_SENT=1 step "$WORK/marker.sh" 5 false 1)" "- 0 hold sent=0"

echo "=== 두 사다리의 단계표 ==="
# 횟수마다 요청 이름이 같아야 한다. 한쪽 숫자만 바뀌면 실패가 섞일 때 단계를 건너뛰거나 되풀이한다.
t_eq "켜진 설정: 횟수 1~7 의 요청이 같다" "$(walk "$WORK/file.sh" 7 true)" "$(walk "$WORK/marker.sh" 7 true)"
t_eq "꺼진 설정: 횟수 1~7 의 요청이 같다" "$(walk "$WORK/file.sh" 7 false)" "$(walk "$WORK/marker.sh" 7 false)"

echo "=== 쉬는 동안 ==="
# file_check_reboot 가 꺼진 채 한계를 넘으면 사다리는 끊김 주기와 같은 간격만큼 쉰다. 사다리를 감싼 분기
# (쉬는 중 / 사다리 / 끊김)를 원문 그대로 잘라 실행한다. 대기 자체(시작·끝·간격)는
# test/cam_link/ladder_hold_retry_test.sh 가 본다.
# gate <블록 파일> <쉬는 중이면 1, 여러 번 돌리려면 "1 1 0" 처럼 차례로> <cam_disconnect_flag> [marker_disc]
# SHOW_EV=1 이면 ISP 근거 로그(ladder_isp_evidence_log)를 부른 사유를 끝에 덧붙인다.
# PARTIAL=1 이면 지금 떠 있는 앱이 prepare 실패로 채널이 빠진 채 뜬 것으로 본다. 월반 판정 대역은 원문과
# 같은 일을 한다(횟수 2 이하일 때만 서고, 서면 횟수를 재적재 단계 3 으로 올린다). 판정 자체는
# test/cam_link/partial_prepare_floor_test.sh 가 본다. NOVIDEO=1 이면 빠진 채널의 영상만 끊긴 것으로 본다(#336).
# 그 판정 대역도 원문과 같은 일을 하고, 판정 자체는 test/cam_link/unlocked_floor_test.sh 가 본다.
gate() {
    (
        KEY=test tag=test ENABLE_VAL=true file_chk_reboot=false
        retry=0 retry_boot=0 retry_total=0 req= asked= ladder_hard_reset_sent=0 ev=
        cam_disconnect_flag=$3 marker_disc=${4:-0} missing_chs=() disc_note=
        DISCONNECT_INIT_CAM_STATE_FILE="$WORK/disc_state"
        logger() { :; }
        ladder_on_hold() { asked=$1; [ "$HOLD" = 1 ]; }
        ladder_hold_start() { :; }
        ladder_isp_evidence_log() { ev="${ev:+$ev,}$1"; }
        file_check_partial_floor() {
            [ "${PARTIAL:-0}" = 1 ] && [ "$retry_total" -le 2 ] || return 1
            retry=$((3 - retry_boot)); retry_total=3
        }
        file_check_unlocked_floor() {
            [ "${NOVIDEO:-0}" = 1 ] && [ "$retry_total" -le 2 ] || return 1
            retry=$((3 - retry_boot)); retry_total=3
        }
        read_driver_disconnect() { echo 0; }
        cam_submit_internal_action() { req="${req:+$req,}$1|$2"; }
        for HOLD in $2; do
            # shellcheck disable=SC1090  # 대상 스크립트에서 잘라낸 블록이다
            source "$1"
        done
        printf '%s retry=%s boot=%s total=%s asked=[%s]%s\n' "${req:--}" "$retry" "$retry_boot" "$retry_total" "$asked" "${SHOW_EV:+ ev=[$ev]}"
    )
}
t_eq "파일 검사: 쉬는 중이면 세지도 요청하지도 않는다" "$(gate "$WORK/file_gate.sh" 1 0)" \
    "- retry=0 boot=0 total=0 asked=[file check failure]"
t_eq "파일 검사: 쉬지 않으면 1 부터 센다" "$(gate "$WORK/file_gate.sh" 0 0)" \
    "gstapp_restart|file check failure retry=1 boot=0 total=1 asked=[file check failure]"
t_eq "파일 검사: 끊김 분기는 쉬는 것과 무관하다" "$(gate "$WORK/file_gate.sh" 1 5)" \
    "module_reload|disconnect file check failure retry=0 boot=0 total=0 asked=[]"
# prepare 실패로 채널이 빠진 채 뜬 앱(PARTIAL)도 쉬는 중에는 예외가 아니다. 쉬는 동안은 세지도 요청하지도
# 않고, 쉰 뒤에 사다리가 다룬다. 예외를 두었던 판에서는 쉬는 중의 재적재가 횟수를 올려 둔 채 대기가 이어져,
# 대기 직후 시작 마커 사다리가 그 횟수를 한계 초과로 봤다(.6 2026-11-24 실측: 3주기 모두 module_reload 만
# 나갔다. 그때는 재적재 자리가 4, 시작 마커 사다리의 한계가 4 였다).
t_eq "파일 검사: 쉬는 중에는 PARTIAL 기동이어도 세지도 요청하지도 않는다" "$(PARTIAL=1 gate "$WORK/file_gate.sh" "1 1 1" 0)" \
    "- retry=0 boot=0 total=0 asked=[file check failure]"
t_eq "파일 검사: 쉰 뒤의 PARTIAL 은 재적재, 하드 리셋 순으로 간다" "$(PARTIAL=1 gate "$WORK/file_gate.sh" "1 0 0" 0)" \
    "module_reload|file check failure,camera_hard_reset|file check failure retry=4 boot=0 total=4 asked=[file check failure]"
t_eq "파일 검사: 쉬지 않을 때의 PARTIAL 월반은 재적재 자리(3)로 간다" "$(PARTIAL=1 gate "$WORK/file_gate.sh" 0 0)" \
    "module_reload|file check failure retry=3 boot=0 total=3 asked=[file check failure]"
t_eq "파일 검사: 쉬는 중 분기는 월반 판정을 부르지 않는다" "$(awk '/ladder_on_hold "file check failure"/ { p = 1 } p && /elif \(\( cam_disconnect_flag == 0x0 \)\); then/ { exit } p' "$WORK/file_gate.sh" | grep -v '^[[:space:]]*#' | grep -c -E 'file_check_partial_floor|cam_submit_internal_action')" 0
t_eq "파일 검사: 영상만 끊긴 채널이면 재적재 자리(3)로 가고, 이어지면 하드 리셋이다" "$(NOVIDEO=1 gate "$WORK/file_gate.sh" "0 0" 0)" \
    "module_reload|file check failure,camera_hard_reset|file check failure retry=4 boot=0 total=4 asked=[file check failure]"
t_eq "파일 검사: 쉬는 중에는 영상만 끊긴 채널이어도 세지도 요청하지도 않는다" "$(NOVIDEO=1 gate "$WORK/file_gate.sh" "1 1" 0)" \
    "- retry=0 boot=0 total=0 asked=[file check failure]"
t_eq "파일 검사: 두 판정이 함께 서도 한 번만 올린다" "$(PARTIAL=1 NOVIDEO=1 gate "$WORK/file_gate.sh" 0 0)" \
    "module_reload|file check failure retry=3 boot=0 total=3 asked=[file check failure]"
t_eq "시작 마커: 영상만 끊긴 채널이어도 예전처럼 1 부터 센다" "$(NOVIDEO=1 gate "$WORK/marker_gate.sh" 0 0 0)" \
    "gstapp_restart|gstapp start marker missing retry=0 boot=1 total=1 asked=[gstapp start marker missing]"
t_eq "시작 마커: 쉬는 중이면 세지도 요청하지도 않는다" "$(gate "$WORK/marker_gate.sh" 1 0 0)" \
    "- retry=0 boot=0 total=0 asked=[gstapp start marker missing]"
t_eq "시작 마커: 쉬지 않으면 1 부터 센다" "$(gate "$WORK/marker_gate.sh" 0 0 0)" \
    "gstapp_restart|gstapp start marker missing retry=0 boot=1 total=1 asked=[gstapp start marker missing]"
t_eq "시작 마커: 끊김 분기는 쉬는 것과 무관하다" "$(gate "$WORK/marker_gate.sh" 1 5 1)" \
    "module_reload|disconnect startup failure retry=0 boot=0 total=0 asked=[]"
# 두 사다리는 횟수를 함께 쓴다. 쉬는 동안 횟수가 0 으로 남아 있어야, 쉰 직후 시작 마커 사다리가 먼저 돌아도
# 1 부터 센다. 단계표가 같으므로 두 검사가 어떤 순서로 실패해도 같은 횟수에서 같은 요청이 나간다 - 재적재(3)
# 뒤에 어느 검사가 실패하든 그 자리(4)가 하드 리셋이다. 드라이버 미적재 사다리의 실패가 섞여 그 자리를
# 건너뛴 채 한계를 넘으면, 포기하기 전에 하드 리셋을 한 번 낸다(#192).
# both <"file|marker|driver:쉬는 중이면 1" …> : PARTIAL 기동이 이어지는 동안 블록을 차례로 돌린다.
# NOVIDEO=1 이면 PARTIAL 기동 대신 빠진 채널의 영상만 끊긴 상태가 이어진다(#336).
# REBOOT=true 면 file_check_reboot 가 켜진 설정이다(기본은 꺼짐).
both() {
    (
        KEY=test tag=test ENABLE_VAL=true file_chk_reboot=${REBOOT:-false}
        retry=0 retry_boot=0 retry_total=0 req= asked= holds=0 ladder_hard_reset_sent=0
        cam_disconnect_flag=0 marker_disc=0 missing_chs=() disc_note=
        DISCONNECT_INIT_CAM_STATE_FILE="$WORK/disc_state"
        logger() { :; }
        ladder_on_hold() { asked=$1; [ "$HOLD" = 1 ]; }
        ladder_hold_start() { holds=$((holds + 1)); }
        ladder_isp_evidence_log() { :; }
        file_check_partial_floor() {
            [ "${NOVIDEO:-0}" = 0 ] && [ "$retry_total" -le 2 ] || return 1
            retry=$((3 - retry_boot)); retry_total=3
        }
        file_check_unlocked_floor() {
            [ "${NOVIDEO:-0}" = 1 ] && [ "$retry_total" -le 2 ] || return 1
            retry=$((3 - retry_boot)); retry_total=3
        }
        read_driver_disconnect() { echo 0; }
        cam_submit_internal_action() { req="${req:+$req,}$1"; }
        for step in "$@"; do
            HOLD=${step##*:}
            # shellcheck disable=SC1090  # 대상 스크립트에서 잘라낸 블록이다
            source "$WORK/${step%%:*}_gate.sh"
        done
        printf '%s total=%s holds=%s\n' "${req:--}" "$retry_total" "$holds"
    )
}
extract_block 'if (( cam_disconnect_flag == 0x0 )) && ladder_on_hold "driver load failure"; then' "$WORK/driver_gate.sh" || exit 1
t_eq "쉰 뒤 시작 마커가 먼저 돌고 파일 검사가 이어지면 재시작, 재적재, 하드 리셋 순으로 간다" "$(both file:1 file:1 marker:0 file:0 file:0)" \
    "gstapp_restart,module_reload,camera_hard_reset total=4 holds=0"
t_eq "쉰 뒤 파일 검사가 먼저 돌면 재적재, 하드 리셋 순으로 간다" "$(both file:1 marker:1 file:0 file:0)" \
    "module_reload,camera_hard_reset total=4 holds=0"
# 재적재(횟수 3) 뒤에 시작 마커 검사가 먼저 실패해도 그 자리(4)가 하드 리셋이다. 그다음 실패에서 포기한다
# (꺼진 설정은 초기화하고 쉰다).
t_eq "재적재 뒤 시작 마커가 먼저 실패해도 하드 리셋 자리다" "$(both file:1 file:0 marker:0)" \
    "module_reload,camera_hard_reset total=4 holds=0"
t_eq "그다음 실패에서 쉰다" "$(both file:1 file:0 marker:0 marker:0)" \
    "module_reload,camera_hard_reset total=0 holds=1"
t_eq "재시작, 재적재 뒤 시작 마커가 먼저 실패해도 같다" "$(both file:1 marker:0 file:0 marker:0)" \
    "gstapp_restart,module_reload,camera_hard_reset total=4 holds=0"
t_eq "켜진 설정: 재적재, 하드 리셋, 재부팅 순이다" "$(REBOOT=true both file:0 marker:0 marker:0)" \
    "module_reload,camera_hard_reset,reboot_fallback total=5 holds=0"
t_eq "켜진 설정: 파일 검사가 끝에 와도 같다" "$(REBOOT=true both file:0 marker:0 file:0)" \
    "module_reload,camera_hard_reset,reboot_fallback total=5 holds=0"
t_eq "켜진 설정: 파일 검사만 이어져도 같다" "$(REBOOT=true both file:0 file:0 file:0)" \
    "module_reload,camera_hard_reset,reboot_fallback total=5 holds=0"
# 영상만 끊긴 채널(#336)도 같은 자리로 올라가므로 섞여도 순서가 같다. 드라이버 미적재나 시작 마커가 먼저 센
# 뒤에 파일 검사가 실패하면 재시작 자리를 건너 재적재로 간다. 미적재 뒤에는 재적재가 두 번 이어질 수 있다.
t_eq "영상만 끊긴 채널: 재적재, 하드 리셋, 재부팅 순이다" "$(NOVIDEO=1 REBOOT=true both file:0 marker:0 file:0)" \
    "module_reload,camera_hard_reset,reboot_fallback total=5 holds=0"
t_eq "영상만 끊긴 채널: 시작 마커가 먼저 실패하면 재시작, 재적재, 하드 리셋 순이다" "$(NOVIDEO=1 both marker:0 file:0 marker:0)" \
    "gstapp_restart,module_reload,camera_hard_reset total=4 holds=0"
t_eq "영상만 끊긴 채널: 드라이버 미적재 뒤에는 재적재가 이어진 다음 하드 리셋이다" "$(NOVIDEO=1 both driver:0 file:0 file:0)" \
    "module_reload,module_reload,camera_hard_reset total=4 holds=0"
t_eq "영상만 끊긴 채널: 꺼진 설정은 하드 리셋 다음 실패에서 쉬고, 쉰 뒤에도 같은 순서다" "$(NOVIDEO=1 both file:0 file:0 file:0 file:1 file:0 file:0)" \
    "module_reload,camera_hard_reset,module_reload,camera_hard_reset total=4 holds=1"
# 쉰 뒤의 새 주기는 표시가 내려간 채 시작한다.
t_eq "꺼진 설정: 주기마다 하드 리셋을 거친 뒤 쉰다" "$(both file:0 marker:0 marker:0 file:0 marker:0 marker:0)" \
    "module_reload,camera_hard_reset,module_reload,camera_hard_reset total=0 holds=2"
# 드라이버 미적재가 네 번 이어지면 횟수가 4 인데 나간 것은 module_reload 뿐이다. 다음 검사는 5 를 한계 초과로
# 보지만, 그때까지 하드 리셋을 낸 적이 없으므로 포기하지 않고 하드 리셋을 낸다. 그다음 실패에서 포기한다.
t_eq "드라이버 미적재로 자리를 건너뛰면 파일 검사가 포기 전에 하드 리셋을 낸다" "$(both driver:0 driver:0 driver:0 driver:0 file:0)" \
    "module_reload,module_reload,module_reload,module_reload,camera_hard_reset total=5 holds=0"
t_eq "시작 마커 검사도 같다" "$(both driver:0 driver:0 driver:0 driver:0 marker:0)" \
    "module_reload,module_reload,module_reload,module_reload,camera_hard_reset total=5 holds=0"
t_eq "그다음 실패에서 쉰다(꺼진 설정)" "$(both driver:0 driver:0 driver:0 driver:0 file:0 marker:0)" \
    "module_reload,module_reload,module_reload,module_reload,camera_hard_reset total=0 holds=1"
t_eq "그다음 실패에서 재부팅을 요청한다(켜진 설정)" "$(REBOOT=true both driver:0 driver:0 driver:0 driver:0 marker:0 file:0)" \
    "module_reload,module_reload,module_reload,module_reload,camera_hard_reset,reboot_fallback total=6 holds=0"
# 쉰 뒤의 새 주기도 표시가 내려간 채 시작한다. 내려가지 않으면 둘째 주기가 하드 리셋 없이 쉰다.
t_eq "꺼진 설정: 건너뛴 주기마다 포기 전에 하드 리셋을 낸다" "$(both driver:0 driver:0 driver:0 driver:0 file:0 file:0 driver:0 driver:0 driver:0 driver:0 marker:0 marker:0)" \
    "module_reload,module_reload,module_reload,module_reload,camera_hard_reset,module_reload,module_reload,module_reload,module_reload,camera_hard_reset total=0 holds=2"
t_eq "드라이버 미적재: 쉬는 중이면 세지도 요청하지도 않는다" "$(gate "$WORK/driver_gate.sh" 1 0)" \
    "- retry=0 boot=0 total=0 asked=[driver load failure]"
t_eq "드라이버 미적재: 쉬지 않으면 1 부터 센다" "$(gate "$WORK/driver_gate.sh" 0 0)" \
    "module_reload|driver load failure retry=0 boot=1 total=1 asked=[driver load failure]"
t_eq "드라이버 미적재: 꺼진 설정의 한계 초과도 쉰다" "$(grep -c -E '^[[:space:]]+ladder_hold_start$' "$WORK/driver_gate.sh")" 1
# ISP 근거 로그는 요청을 고르기 직전에 한 번 남긴다. 쉬는 중이거나 끊김 분기면 남기지 않고, 드라이버가
# 올라와 있지 않은 드라이버 미적재 사다리에서도 남기지 않는다.
t_eq "파일 검사: 요청을 낼 때마다 ISP 근거를 한 번 남긴다" "$(SHOW_EV=1 gate "$WORK/file_gate.sh" "0 0" 0)" \
    "gstapp_restart|file check failure,gstapp_restart|file check failure retry=2 boot=0 total=2 asked=[file check failure] ev=[file check failure,file check failure]"
t_eq "파일 검사: 쉬는 중에는 ISP 근거도 남기지 않는다" "$(SHOW_EV=1 gate "$WORK/file_gate.sh" 1 0)" \
    "- retry=0 boot=0 total=0 asked=[file check failure] ev=[]"
t_eq "파일 검사: 끊김 분기에서는 ISP 근거를 남기지 않는다" "$(SHOW_EV=1 gate "$WORK/file_gate.sh" 0 5)" \
    "module_reload|disconnect file check failure retry=0 boot=0 total=0 asked=[] ev=[]"
t_eq "시작 마커: 요청을 낼 때 ISP 근거를 한 번 남긴다" "$(SHOW_EV=1 gate "$WORK/marker_gate.sh" 0 0 0)" \
    "gstapp_restart|gstapp start marker missing retry=0 boot=1 total=1 asked=[gstapp start marker missing] ev=[gstapp start marker missing]"
t_eq "시작 마커: 쉬는 중에는 ISP 근거도 남기지 않는다" "$(SHOW_EV=1 gate "$WORK/marker_gate.sh" 1 0 0)" \
    "- retry=0 boot=0 total=0 asked=[gstapp start marker missing] ev=[]"
t_eq "시작 마커: 끊김 분기에서는 ISP 근거를 남기지 않는다" "$(SHOW_EV=1 gate "$WORK/marker_gate.sh" 0 5 1)" \
    "module_reload|disconnect startup failure retry=0 boot=0 total=0 asked=[] ev=[]"
t_eq "드라이버 미적재: ISP 근거를 남기지 않는다" "$(SHOW_EV=1 gate "$WORK/driver_gate.sh" 0 0)" \
    "module_reload|driver load failure retry=0 boot=1 total=1 asked=[driver load failure] ev=[]"

echo "=== 하드 리셋을 내는 곳 ==="
# 끊김 경로(케이블이 빠진 상태의 주기 복구)와 드라이버 적재 실패는 하드 리셋을 내지 않는다.
# 감시가 내는 곳은 위 두 블록(각각 자리와 포기 전), 최종 경로 정체(action 변수로 고른다), 그리고
# file_check_reboot 가 꺼진 채 DEGRADED 에 머물 때의 주기 재시도(maybe_retry_degraded)다.
t_eq "직접 제출은 다섯 곳" "$(grep -c 'cam_submit_internal_action camera_hard_reset ' "$CHK")" 5
t_eq "그중 하나는 DEGRADED 주기 재시도" "$(grep -c 'cam_submit_internal_action camera_hard_reset "degraded periodic recovery" 1; then$' "$CHK")" 1
t_eq "파일 검사 블록 안에 둘(자리, 포기 전)" "$(grep -c 'cam_submit_internal_action camera_hard_reset ' "$WORK/file.sh")" 2
t_eq "시작 마커 블록 안에 둘(자리, 포기 전)" "$(grep -c 'cam_submit_internal_action camera_hard_reset ' "$WORK/marker.sh")" 2
# 표시는 횟수를 0 으로 되돌리는 모든 자리에서 함께 내린다. 한 곳이라도 빠지면 다음 주기가 하드 리셋 없이 포기한다.
t_eq "횟수를 0 으로 되돌리는 자리는 다섯" "$(grep -c -E '^[[:space:]]*retry_total=0$' "$CHK")" 5
t_eq "그 다섯 자리 모두 바로 뒤에서 표시를 내린다" "$(grep -A1 -E '^[[:space:]]*retry_total=0$' "$CHK" | grep -c -E '^[[:space:]]*ladder_hard_reset_sent=0$')" 5
t_eq "표시를 세우는 곳은 넷(두 사다리의 자리와 포기 전)" "$(grep -c -E '^[[:space:]]+ladder_hard_reset_sent=1$' "$CHK")" 4
t_eq "변수로 고르는 곳은 최종 경로 정체 하나" "$(grep -c 'action=camera_hard_reset' "$CHK")" 1

t_summary "감시 사다리"
