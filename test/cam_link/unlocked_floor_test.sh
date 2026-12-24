#!/bin/bash
# chk_cam_operate.sh 의 영상이 끊긴 채널에서 앱 재시작을 건너뛰는 판정(file_check_unlocked_floor, #336) 검증
# 사용법: bash test/cam_link/unlocked_floor_test.sh
#
# 배경: ISP 는 프레임을 내는데 시리얼라이저의 영상 송출만 끊기면 gstapp_restart 로는 돌아오지 않는다. 앱을 다시
# 시작해도 드라이버가 이미 초기화된 카메라를 그대로 쓰기 때문이다(2026-12-24 보드에서 ch1·ch3 한 번씩: 재시작
# 2회로 회복하지 않고 module_reload 에서 회복). 파일 검사 사다리는 드라이버 health_raw 를 두 번 읽어 그 상태인
# 채널이 이번에 빠진 채널과 겹치면 module_reload 단계로 올라야 하고, 그 밖에는 예전과 똑같이 가야 한다.
#
# 파일 검사 사다리의 분기, 근거 로그, 두 월반 판정을 모두 원문 그대로 잘라 health_raw 파일을 바꿔 가며 돌린다.
# UNLOCKED_FLOOR_DAEMON=<경로> 로 다른 사본을 시험할 수 있다. 변경 전 스크립트는 첫 요청이 달라 실패한다:
#   git show 5428868:dist/pim/opt/pim/bin/chk_cam_operate.sh > /tmp/chk_old.sh
#   UNLOCKED_FLOOR_DAEMON=/tmp/chk_old.sh bash test/cam_link/unlocked_floor_test.sh
source "$(dirname "$0")/lib.sh"

CHK=${UNLOCKED_FLOOR_DAEMON:-$PIM_BIN/chk_cam_operate.sh}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

awk '/^SYSFS_HEALTH_I2C2=/ { p = 1 } p { print } p && /^}$/ { exit }' "$CHK" > "$WORK/fn.sh"
grep -q '^ladder_isp_evidence_log() {' "$WORK/fn.sh" || { echo "근거 로그 구간 추출 실패 ($CHK)" >&2; exit 1; }
t_extract_func "$CHK" file_check_partial_floor "$WORK/partial.sh" || exit 1
cat "$WORK/partial.sh" >> "$WORK/fn.sh"
# 변경 전 스크립트에는 이 함수가 없다. 그때는 사다리의 요청이 달라지는 것으로 드러난다.
if grep -q '^file_check_unlocked_floor() {' "$CHK"; then
    t_extract_func "$CHK" file_check_unlocked_floor "$WORK/unlocked.sh" || exit 1
    cat "$WORK/unlocked.sh" >> "$WORK/fn.sh"
fi
# 파일 검사 사다리를 감싼 분기(쉬는 중 / 사다리 / 끊김)를 같은 들여쓰기의 fi 까지 자른다.
awk -v f='if (( cam_disconnect_flag == 0x0 )) && ladder_on_hold "file check failure"; then' '
    !p { l = $0; sub(/^[ \t]+/, "", l); if (l == f) { p = 1; ind = substr($0, 1, length($0) - length(l)) } }
    p  { print }
    p && $0 == ind "fi" { exit }
' "$CHK" > "$WORK/gate.sh"
if [ "$(tail -n 1 "$WORK/gate.sh" | tr -d ' \t')" != "fi" ] || ! bash -n "$WORK/gate.sh" || ! bash -n "$WORK/fn.sh"; then
    echo "파일 검사 분기 추출 실패 ($CHK)" >&2
    exit 1
fi

# dev <장치> <채널…> : 그 장치의 두 읽기를 만든다. 채널 = "<번호>:<첫 읽기>:<둘째 읽기>", 읽기 = "<카운터>/<video_lock>"
# 카운터 null 은 읽지 못한 것이고, video_lock 이 - 이면 그 키가 없다(예전 드라이버).
# S1·S2=두 읽기의 streaming(기본 true), B1·B2=busy(기본 false), EN=enabled, UP=link.up(기본 true)
dev() {
    local name=$1 k spec n r1 r2 r cnt lk chs st bs adapter=1
    shift
    [ "$name" = i2c2 ] && adapter=2
    for k in 1 2; do
        chs=""
        for spec in "$@"; do
            IFS=: read -r n r1 r2 <<<"$spec"
            r=$r1; [ "$k" = 2 ] && r=$r2
            cnt=${r%%/*}; lk=${r##*/}
            chs+="${chs:+,}{\"channel\":$n,\"enabled\":${EN:-true},\"link\":{\"up\":${UP:-true}},\"isp\":{\"status\":\"OK\",\"hinf_count\":$cnt}"
            [ "$lk" = - ] || chs+=",\"video_lock\":{\"status\":\"$lk\"}"
            chs+="}"
        done
        st=${S1:-true}; bs=${B1:-false}
        [ "$k" = 2 ] && { st=${S2:-true}; bs=${B2:-false}; }
        printf '{"schema":%s,"adapter":%s,"busy":%s,"streaming":%s,"channels":[%s]}\n' \
            "${SCHEMA:-1}" "$adapter" "$bs" "$st" "$chs" > "$WORK/s$k/$name"
    done
}
reset_samples() { rm -rf "$WORK/s1" "$WORK/s2"; mkdir -p "$WORK/s1" "$WORK/s2"; }

# ladder <실패 횟수> <빠진 채널…> : 파일 검사가 이어서 실패할 때 나가는 요청을 이어 붙인다. 두 읽기는 실패마다 같은
# 파일을 본다. 끝에 "total=<횟수>" 를 붙인다. BOOT0=시작할 때의 retry_boot, HOLD=1 이면 사다리가 쉬는 중이다.
# DISC=<플래그> 이면 끊김 분기로 간다.
ladder() {
    local n=$1
    shift
    (
        # shellcheck disable=SC2034  # 잘라낸 구간이 읽는다
        KEY=RST tag=chk_cam_operate.sh ENABLE_VAL=true file_chk_reboot=true PIM_CAMERA_RUNTIME_JSON="$WORK/none"
        # shellcheck disable=SC2034
        PIM_CAMERA_RUN_DIR="$WORK/none" DISCONNECT_INIT_CAM_STATE_FILE="$WORK/disc_state"
        # shellcheck disable=SC1090,SC1091  # 대상 스크립트에서 잘라낸 구간이다
        source "$WORK/fn.sh"
        # shellcheck disable=SC2034
        SYSFS_HEALTH_I2C2="$WORK/cur/i2c2" SYSFS_HEALTH_I2C1="$WORK/cur/i2c1"
        retry=0 retry_boot=${BOOT0:-0} retry_total=${BOOT0:-0} req=()
        # shellcheck disable=SC2034
        ladder_hard_reset_sent=0 cam_disconnect_flag=${DISC:-0} missing_chs=("$@")
        logger() { printf '%s\n' "$*" >> "$WORK/log"; }
        sleep() { rm -rf "$WORK/cur"; cp -r "$WORK/s2" "$WORK/cur"; }
        ladder_on_hold() { [ "${HOLD:-0}" = 1 ]; }
        ladder_hold_start() { :; }
        read_driver_disconnect() { echo 0; }
        cam_submit_internal_action() { req+=("$1"); }
        : > "$WORK/log"
        for ((i = 0; i < n; i++)); do
            rm -rf "$WORK/cur"; cp -r "$WORK/s1" "$WORK/cur"
            # shellcheck disable=SC1091
            source "$WORK/gate.sh"
        done
        echo "${req[*]:--} total=$retry_total"
    )
}
OLD="gstapp_restart gstapp_restart module_reload camera_hard_reset reboot_fallback total=5"

echo "=== 앱 재시작을 건너뛰는 경우 ==="
reset_samples
dev i2c2 0:0/N/A:0/N/A "1:78/LOCKED:94/LOCKED"
dev i2c1 "2:10/LOCKED:25/LOCKED" "3:78/UNLOCKED:94/UNLOCKED"
t_eq "빠진 ch3 의 카운터가 가고 두 번 모두 UNLOCKED: 첫 요청이 module_reload" "$(ladder 1 ch3)" "module_reload total=3"
t_eq "건너뛴 이유와 채널이 로그 한 줄로 남는다" "$(grep -c 'local0.error .*skip gstapp_restart: ch3 .*UNLOCKED' "$WORK/log")" 1
t_eq "이어서 실패하면 하드 리셋, 재부팅 순이다(순서와 한도는 그대로)" "$(ladder 3 ch3)" \
    "module_reload camera_hard_reset reboot_fallback total=5"
t_eq "이유 로그는 단계를 올린 첫 실패에만 남는다" "$(grep -c 'skip gstapp_restart' "$WORK/log")" 1
t_eq "한 링크의 두 채널이 함께 빠지고 한쪽만 UNLOCKED" "$(ladder 1 ch2 ch3)" "module_reload total=3"
t_eq "로그에는 UNLOCKED 인 채널만 적는다" "$(grep -c 'skip gstapp_restart: ch3 ' "$WORK/log")" 1
t_eq "시작 마커 사다리가 먼저 센 횟수가 있어도 합계 3 이 된다" "$(BOOT0=1 ladder 1 ch3)" "module_reload total=3"
t_eq "그 뒤의 실패는 하드 리셋 자리(4)다" "$(BOOT0=1 ladder 2 ch3)" "module_reload camera_hard_reset total=4"
dev i2c2 "0:119/UNLOCKED:134/UNLOCKED" "1:120/UNLOCKED:135/UNLOCKED"
t_eq "다른 장치의 채널도 같다" "$(ladder 1 ch0 ch1)" "module_reload total=3"
t_eq "여러 채널이면 모두 적는다" "$(grep -c 'skip gstapp_restart: ch0,ch1 ' "$WORK/log")" 1
rm -f "$WORK/s1/i2c2" "$WORK/s2/i2c2"
t_eq "다른 장치를 읽지 못해도 읽은 장치로 판정한다" "$(ladder 1 ch3)" "module_reload total=3"

echo "=== 예전과 같은 경우(요청의 종류와 횟수) ==="
# same <설명> <빠진 채널…> : 다섯 번 이어 실패할 때의 요청이 예전 순서와 같고 이유 로그(끝의 0)가 없는지 본다.
# 표본은 부르기 전에 만든다.
same() {
    local desc=$1
    shift
    t_eq "$desc" "$(ladder 5 "$@") $(grep -c 'skip gstapp_restart' "$WORK/log")" "$OLD 0"
}
one() { reset_samples; dev i2c1 "2:10/LOCKED:25/LOCKED" "3:$1"; }
one 78/LOCKED:94/LOCKED;       same "LOCKED" ch3
one 78/UNKNOWN:94/UNKNOWN;     same "UNKNOWN" ch3
one 78/BLOCKED:94/BLOCKED;     same "BLOCKED" ch3
one 78/UNLOCKED:94/LOCKED;     same "두 읽기가 다름(UNLOCKED>LOCKED)" ch3
one 78/LOCKED:94/UNLOCKED;     same "두 읽기가 다름(LOCKED>UNLOCKED)" ch3
one 78/-:94/-;                 same "video_lock 이 없는 드라이버" ch3
one 78/-:94/UNLOCKED;          same "첫 읽기에만 video_lock 이 없음" ch3
one 78/UNLOCKED:78/UNLOCKED;   same "카운터가 멈춤(STALL)" ch3
one null/UNLOCKED:94/UNLOCKED; same "첫 읽기의 카운터가 없음" ch3
one 78/UNLOCKED:null/UNLOCKED; same "둘째 읽기의 카운터가 없음" ch3
lost=78/UNLOCKED:94/UNLOCKED
S1=false S2=false one "$lost"; same "두 번 모두 스트리밍 중이 아님" ch3
S1=false one "$lost";          same "첫 읽기에 스트리밍 중이 아님" ch3
S2=false one "$lost";          same "둘째 읽기에 스트리밍 중이 아님" ch3
B1=true one "$lost";           same "첫 읽기가 busy" ch3
B2=true one "$lost";           same "둘째 읽기가 busy" ch3
EN=false one "$lost";          same "끈 채널" ch3
UP=false one "$lost";          same "링크가 내려감" ch3
SCHEMA=2 one "$lost";          same "알 수 없는 schema" ch3
one "$lost";                   same "빠지지 않은 채널만 UNLOCKED" ch0 ch2
printf 'not json\n' > "$WORK/s2/i2c1"; same "둘째 읽기가 JSON 이 아님" ch3
rm -f "$WORK/s2/i2c1";         same "둘째 읽기 실패" ch3
reset_samples;                 same "두 장치 모두 읽지 못함" ch3

echo "=== 단계와 분기 ==="
one "$lost"
t_eq "이미 module_reload 구간이면 손대지 않는다" "$(BOOT0=2 ladder 1 ch3)" "module_reload total=3"
t_eq "그때는 이유 로그도 없다" "$(grep -c 'skip gstapp_restart' "$WORK/log")" 0
t_eq "하드 리셋 구간도 손대지 않는다" "$(BOOT0=3 ladder 1 ch3)" "camera_hard_reset total=4"
t_eq "사다리가 쉬는 중이면 세지도 요청하지도 않는다" "$(HOLD=1 ladder 2 ch3)" "- total=0"
t_eq "끊김 분기는 이 판정을 쓰지 않는다" "$(DISC=8 ladder 1 ch3)" "module_reload total=0"
t_eq "끊김 분기에는 이유 로그가 없다" "$(grep -c 'skip gstapp_restart' "$WORK/log")" 0
# 앞 실패의 판정이 다음 실패로 넘어오면 안 된다. 첫 실패 뒤 두 장치를 읽지 못하게 바꾼다.
stale() (
    # shellcheck disable=SC1090,SC1091
    source "$WORK/fn.sh"
    # shellcheck disable=SC2034
    KEY=RST tag=t SYSFS_HEALTH_I2C2="$WORK/none" SYSFS_HEALTH_I2C1="$WORK/cur/i2c1"
    logger() { :; }
    sleep() { rm -rf "$WORK/cur"; cp -r "$WORK/s2" "$WORK/cur"; }
    rm -rf "$WORK/cur"; cp -r "$WORK/s1" "$WORK/cur"
    ladder_isp_evidence_log a
    rm -rf "$WORK/cur"
    ladder_isp_evidence_log b
    # shellcheck disable=SC2034
    retry=1 retry_boot=0 retry_total=1
    file_check_unlocked_floor ch3
    echo "$? $retry_total"
)
t_eq "읽지 못한 회차는 앞 회차의 값을 쓰지 않는다" "$(stale 2>/dev/null)" "1 1"
# 시작 마커와 최종 경로 정체 사다리에는 넣지 않았다. 기동 구간에서 오판하지 않는지 재지 않았고(시작 마커),
# 다른 두 사다리보다 늦게 걸린다(최종 경로).
t_eq "부르는 곳은 파일 검사 사다리 하나" "$(grep -c -E '^[[:space:]]+file_check_unlocked_floor "' "$CHK") $(grep -c 'file_check_unlocked_floor "' "$WORK/gate.sh")" "1 1"

t_summary "UNLOCKED 월반"
