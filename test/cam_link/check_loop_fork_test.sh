#!/bin/bash
# 점검 루프(BG_Check_for_pim.sh)와 그 점검 스크립트가 평상시에 띄우는 외부 명령을 고정한다 (#272)
# 사용법: bash test/cam_link/check_loop_fork_test.sh
#
# 점검 루프는 약 3초마다 돈다. 한 바퀴에 date·basename·bc·cat·lspci·pgrep 같은 명령을 여럿
# 띄우면 감시가 카메라 처리보다 CPU 를 더 쓴다(보드 실측: 이 루프 하나가 보드의 7.5%).
# 그래서 평상시 경로가 띄우는 외부 명령을 이름과 횟수까지 그대로 단언한다. 명령이 다시
# 들어오면 이 테스트가 실패한다. 판정이 예전과 같은지도 함께 본다.
#
# 방법: PATH 를 스텁 디렉터리 하나로만 둔다. 스텁은 이름을 기록한 뒤 진짜 명령을 실행하거나
# 정해 둔 출력을 낸다. 스텁이 없는 명령은 command_not_found_handle 이 "?이름" 으로 기록하므로
# 목록에 없던 명령도 드러난다. 스크립트의 고정 경로(FLAG_PATH·sysfs 등)는 사본에서 바꾼다.
# 한계: 명령 치환 서브셸처럼 exec 가 없는 fork 는 여기서 보이지 않는다. 절대 경로로 부른 명령도 PATH 를
# 거치지 않아 기록되지 않으므로, 바꾼 스크립트에 그런 호출이 없는지는 맨 끝에서 따로 단언한다.
source "$(dirname "$0")/lib.sh"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
STUB="$WORK/stub"; CALLS="$WORK/calls"; FLAGS="$WORK/flags"
mkdir -p "$STUB" "$FLAGS"
ORIG_PATH=$PATH

# 이름을 기록하고 진짜 명령을 실행하는 스텁. 진짜 명령의 경로는 PATH 를 바꾸기 전에 찾아 둔다.
rec_real() {
    local name real
    for name in "$@"; do
        real=$(type -P "$name") || { echo "이 테스트에는 $name 이 필요하다(보드 스크립트가 쓰는 명령)" >&2; exit 1; }
        printf '#!/bin/sh\necho %s >> "%s"\nexec "%s" "$@"\n' "$name" "$CALLS" "$real" > "$STUB/$name"
        chmod +x "$STUB/$name"
    done
}
# 이름을 기록하고 정해 둔 셸 본문만 실행하는 스텁. $1=이름 $2=본문
rec_fake() {
    printf '#!/bin/sh\necho %s >> "%s"\n%s\n' "$1" "$CALLS" "$2" > "$STUB/$1"
    chmod +x "$STUB/$1"
}
rec_real date basename bc cat tr grep head cut awk touch mkdir rm
rec_fake logger 'exit 0'
rec_fake sleep 'exit 0'
rec_fake ping 'exit 1'
rec_fake lspci 'echo "01:00.0 Ethernet controller: Marvell Technology Group Ltd. Device 2b42 (rev 11)"'
rec_fake df 'echo "/dev/mmcblk1p1 30000000 100 29999900 1% /mnt/sd_cam"'
rec_fake iw 'echo "phy#0"; echo "	Interface wlp1s0"'
rec_fake ifconfig 'echo "wlp1s0: flags=4163"; echo "        inet 10.0.0.2  netmask 255.255.255.0"'
rec_fake i2ctransfer 'echo 0xda'
rec_fake pgrep "name=; for a; do name=\$a; done; [ -s \"$WORK/pgrep.\$name\" ] || exit 1; while IFS= read -r pid; do echo \"\$pid\"; done < \"$WORK/pgrep.\$name\""
rec_fake mcp_trust_test "IFS= read -r v < \"$WORK/volt_in\"; printf '%s\\nPower current : 0.4192\\n' \"\$v\""

# 스텁이 없는 명령을 기록한다. 스크립트를 따로 띄울 때는 BASH_ENV 로, 이 셸에서는 직접 정의해 건다.
printf 'command_not_found_handle() { echo "?$1" >> "%s"; return 127; }\n' "$CALLS" > "$WORK/env.sh"
# shellcheck disable=SC1091
source "$WORK/env.sh"

# 기록된 호출을 "이름*횟수 …" (이름순) 한 줄로 내고 기록을 비운다. 내장 명령만 쓴다.
WATCH=(awk basename bc cat cut date df grep head i2ctransfer ifconfig iw logger lspci mcp_trust_test mkdir pgrep ping rm sleep touch tr)
calls() {
    local line name out="" n
    declare -A cnt=()
    if [ -e "$CALLS" ]; then
        while IFS= read -r line; do cnt[$line]=$(( ${cnt[$line]:-0} + 1 )); done < "$CALLS"
    fi
    for name in "${WATCH[@]}"; do
        n=${cnt[$name]:-0}
        [ "$n" -gt 0 ] && out="$out${out:+ }$name*$n"
        unset "cnt[$name]"
    done
    for name in "${!cnt[@]}"; do out="$out${out:+ }$name*${cnt[$name]}"; done
    : > "$CALLS"
    printf '%s' "$out"
}
# 스크립트 사본을 스텁 PATH 로 돌린다. 결과 코드는 RC 에 둔다.
run_script() {
    RC=0
    PATH="$STUB" BASH_ENV="$WORK/env.sh" /bin/bash "$@" > /dev/null 2>&1 || RC=$?
}
# 이 셸에 불러 둔 함수를 스텁 PATH 로 돌린다(함수의 전역 변수가 호출 사이에 유지된다).
strict() {
    RC=0
    PATH="$STUB"
    "$@" > /dev/null 2>&1 || RC=$?
    PATH=$ORIG_PATH
}
# 사본을 만들고 치환이 실제로 들어갔는지 확인한다. $1=원본 $2=사본 $3=들어 있어야 할 줄(고정 문자열) 나머지=sed 식
mk_copy() {
    local src="$1" dst="$2" want="$3"; shift 3
    sed "$@" "$src" > "$dst"
    grep -qF -- "$want" "$dst" || { echo "치환 실패: $(basename "$src") — $want" >&2; exit 1; }
}
flag_state() { [ -e "$FLAGS/$1" ] && printf Y || printf N; }
# 카메라 오류 표시(err_cam*) 파일 수
cam_flag_count() { local f n=0; for f in "$FLAGS"/err_cam*; do [ -e "$f" ] && n=$((n + 1)); done; printf '%s' "$n"; }
# 표시 파일의 첫 줄이 "YYYY-MM-DD HH:MM:SS,mmm<꼬리>" 이고 그 시각이 지금(로컬 시간)과 5초 안인지 본다.
# $1=설명 $2=파일 $3=꼬리(고정 문자열)
ts_check() {
    local line="" stamp want_a want_b
    { IFS= read -r line < "$2"; } 2>/dev/null
    stamp=${line:0:19}
    printf -v want_a '%(%Y-%m-%d %H:%M)T' -1
    printf -v want_b '%(%Y-%m-%d %H:%M)T' "$((EPOCHSECONDS - 5))"
    if [[ ${line:0:23} =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}:[0-9]{2},[0-9]{3}$ ]] && [ "${line:23}" = "$3" ] &&
       { [ "${stamp:0:16}" = "$want_a" ] || [ "${stamp:0:16}" = "$want_b" ]; }; then
        t_ok "$1"
    else
        t_bad "$1 → [$line]"
    fi
}

echo "=== gstapp_playing — 찾은 pid 를 기억해 pgrep 을 매번 돌리지 않는다 ==="
t_extract_func "$PIM_BIN/BG_Check_for_pim.sh" gstapp_playing "$WORK/f_playing" || exit 1
# shellcheck disable=SC1090,SC1091
source "$WORK/f_playing"
export PIM_CAMERA_SESSION_TIME_FILE="$WORK/start_video_time_chk"
export PIM_CAMERA_PROC_ROOT="$WORK/proc"
unset PIM_CAMERA_APP
gstapp_pid=""
mkdir -p "$WORK/proc/4242" "$WORK/proc/4343" "$WORK/proc/5151"
echo gstApp > "$WORK/proc/4242/comm"; echo gstApp > "$WORK/proc/4343/comm"; echo PIMCAM > "$WORK/proc/5151/comm"
: > "$PIM_CAMERA_SESSION_TIME_FILE"; : > "$CALLS"
echo 4242 > "$WORK/pgrep.gstApp"
strict gstapp_playing; t_eq "처음: pgrep 으로 찾는다" "$RC/$(calls)" "0/pgrep*1"
strict gstapp_playing; t_eq "다음 바퀴: 기억한 pid 의 comm 만 본다" "$RC/$(calls)" "0/"
strict gstapp_playing; strict gstapp_playing
t_eq "여러 바퀴가 지나도 pgrep 을 띄우지 않는다" "$RC/$(calls)" "0/"
echo bash > "$WORK/proc/4242/comm"; : > "$WORK/pgrep.gstApp"
strict gstapp_playing; t_eq "그 pid 를 다른 프로그램이 쓰고 앱이 없음 → 재생 아님" "$RC/$(calls)" "1/pgrep*1"
echo 4343 > "$WORK/pgrep.gstApp"
strict gstapp_playing; t_eq "앱이 새 pid 로 다시 뜸 → 다시 찾는다" "$RC/$(calls)" "0/pgrep*1"
strict gstapp_playing; t_eq "새 pid 를 기억한다" "$RC/$(calls)" "0/"
rm -rf "$WORK/proc/4343"; : > "$WORK/pgrep.gstApp"
strict gstapp_playing; t_eq "기억한 pid 가 사라지고 앱이 없음 → 재생 아님" "$RC/$(calls)" "1/pgrep*1"
mkdir -p "$WORK/proc/4343"; echo gstApp > "$WORK/proc/4343/comm"; echo 4343 > "$WORK/pgrep.gstApp"
strict gstapp_playing; : > "$CALLS"
rm -f "$PIM_CAMERA_SESSION_TIME_FILE"
strict gstapp_playing; t_eq "마커가 없으면 프로세스를 보지 않고 재생 아님" "$RC/$(calls)" "1/"
: > "$PIM_CAMERA_SESSION_TIME_FILE"; echo 5151 > "$WORK/pgrep.PIMCAM"
PIM_CAMERA_APP=PIMCAM strict gstapp_playing
t_eq "PIMCAM 구성: 기억한 gstApp pid 를 쓰지 않고 PIMCAM 을 찾는다" "$RC/$(calls)" "0/pgrep*1"
: > "$WORK/pgrep.PIMCAM"; echo other > "$WORK/proc/5151/comm"
PIM_CAMERA_APP=PIMCAM strict gstapp_playing
t_eq "PIMCAM 구성: gstApp 만 있으면 재생 아님" "$RC/$(calls)" "1/pgrep*1"
printf '4242\n4343\n' > "$WORK/pgrep.gstApp"; echo gstApp > "$WORK/proc/4242/comm"; gstapp_pid=""
strict gstapp_playing; t_eq "pgrep 이 pid 를 여럿 내면 첫 줄만 기억한다" "$RC/$gstapp_pid" "0/4242"
: > "$CALLS"

echo
echo "=== check_driver_disconnect — sysfs 값을 내장 read 로 읽는다 ==="
t_extract_func "$PIM_BIN/BG_Check_for_pim.sh" check_driver_disconnect "$WORK/f_drv" || exit 1
# shellcheck disable=SC1090,SC1091
source "$WORK/f_drv"
FLAG_PATH="$FLAGS"; cam_ch_bit=15
SYSFS_LINK_I2C2="$WORK/link2"; SYSFS_LINK_I2C1="$WORK/link1"
echo 0 > "$SYSFS_LINK_I2C2"; echo 0 > "$SYSFS_LINK_I2C1"
strict check_driver_disconnect
t_eq "끊김 없음: 결과와 띄운 명령" "$RC/$drv_disconnect_mask/$(calls)" "1/0/"
echo -1 > "$SYSFS_LINK_I2C2"; rm -f "$SYSFS_LINK_I2C1"
strict check_driver_disconnect
t_eq "미초기화(-1)와 읽기 실패: 원시값을 남기고 띄운 명령 없음" "$RC/$drv_raw_i2c2/$drv_raw_i2c1/$(calls)" "1/-1/0/"
echo 3 > "$SYSFS_LINK_I2C2"; echo 0 > "$SYSFS_LINK_I2C1"
strict check_driver_disconnect
t_eq "i2c2 두 채널 끊김: 마스크와 표시 파일" "$RC/$drv_disconnect_mask/$drv_mask_i2c2/$(flag_state err_cam0.log)$(flag_state err_cam1.log)$(flag_state err_cam2.log)" "0/3/3/YYN"
rm -f "$FLAGS"/err_*; : > "$CALLS"

echo
echo "=== CLEAR_CHK_LOG — 지울 것이 있을 때만 rm 을 한 번 띄운다 ==="
awk '/^function CLEAR_CHK_LOG\(\)/ {p=1} p {print} p && /^}$/ {exit}' "$PIM_BIN/BG_Check_for_pim.sh" > "$WORK/f_clear"
grep -q '^function CLEAR_CHK_LOG' "$WORK/f_clear" || { echo "CLEAR_CHK_LOG 추출 실패" >&2; exit 1; }
# shellcheck disable=SC1090,SC1091
source "$WORK/f_clear"
strict CLEAR_CHK_LOG
t_eq "지울 것 없음: 표시 파일을 만들고 띄운 명령 없음" "$(flag_state bg_chk_flag.bin)/$(calls)" "Y/"
printf 5 > "$FLAGS/bg_chk_flag.bin"; : > "$FLAGS/err_cam0.log"; : > "$FLAGS/err_voltage.log"; : > "$FLAGS/wifi_connected.log"
strict CLEAR_CHK_LOG
t_eq "오류 표시와 WiFi 표시를 지우고 플래그 값은 둔다" \
     "$(flag_state err_cam0.log)$(flag_state err_voltage.log)$(flag_state wifi_connected.log)/$(< "$FLAGS/bg_chk_flag.bin")/$(calls)" "NNN/5/rm*1"
: > "$FLAGS/wifi_connected.log"
strict CLEAR_CHK_LOG
t_eq "WiFi 표시만 있어도 지운다" "$(flag_state wifi_connected.log)/$(calls)" "N/rm*1"
ln -s "$WORK/nowhere" "$FLAGS/err_eth1.log"
strict CLEAR_CHK_LOG
[ -L "$FLAGS/err_eth1.log" ] && left=Y || left=N
t_eq "끊긴 링크인 오류 표시도 지운다" "$left/$(calls)" "N/rm*1"

echo
echo "=== cam_reset_streak — 시각을 date 없이 적는다 ==="
(
    export STATE_DIR="$WORK/cam_state"
    # shellcheck disable=SC1090,SC1091
    source "$PIM_LIB/cam_state.sh"
    cam_state_init
    : > "$CALLS"
    before=$EPOCHSECONDS
    PATH="$STUB"; cam_reset_streak; PATH=$ORIG_PATH
    ts=$(< "$STATE_DIR/timestamp")
    [[ $ts =~ ^[0-9]+$ ]] && [ "$ts" -ge "$before" ] && [ "$ts" -le $((before + 5)) ] && fresh=Y || fresh=N
    printf '%s/%s/%s/%s' "$(< "$STATE_DIR/streak")" "$(< "$STATE_DIR/state")" "$fresh" "$(calls)"
) > "$WORK/streak_out"
t_eq "streak 0·healthy·방금 시각, 띄운 명령 없음" "$(< "$WORK/streak_out")" "0/healthy/Y/"

echo
echo "=== chk_cpu_temp.sh — 판정과 띄운 명령 ==="
mk_copy "$PIM_BIN/chk_cpu_temp.sh" "$WORK/cpu.sh" "THERMAL_TEMP_FILE=\"$WORK/temp_in\"" \
    -e "s#^FLAG_PATH=\"/tmp\"#FLAG_PATH=\"$FLAGS\"#" \
    -e "s#^THERMAL_TEMP_FILE=.*#THERMAL_TEMP_FILE=\"$WORK/temp_in\"#" \
    -e "s#/tmp/temp#$WORK/last_temp#g"
[ "$(grep -cF "$WORK/last_temp" "$WORK/cpu.sh")" -eq 2 ] || { echo "chk_cpu_temp 사본의 /tmp/temp 치환이 두 곳이 아니다" >&2; exit 1; }
# $1=설명 $2=센서 값("-"면 파일 없음) $3=기대 rc/표시
cpu_case() {
    rm -f "$FLAGS"/err_* "$WORK/temp_in"; : > "$CALLS"
    [ "$2" = "-" ] || printf '%s\n' "$2" > "$WORK/temp_in"
    run_script "$WORK/cpu.sh"
    t_eq "$1" "$RC/$(flag_state err_cpu_temp.log)" "$3"
}
cpu_case "58.0도 → 정상" 58000 "0/N"
t_eq "정상일 때 띄운 명령 없음" "$(calls)" ""
cpu_case "84.999도 → 정상(1000 으로 나눈 몫 84)" 84999 "0/N"
cpu_case "85.0도 → 오류" 85000 "1/Y"
cpu_case "95.0도 → 오류" 95000 "1/Y"
cpu_case "영하 5도 → 정상" -5000 "0/N"
cpu_case "빈 값 → 오류" "" "1/Y"
cpu_case "센서 파일 없음 → 오류" - "1/Y"
cpu_case "95.0도 다시(표시 내용 확인용)" 95000 "1/Y"
ts_check "온도 오류 표시의 시각 형식" "$FLAGS/err_cpu_temp.log" " CPU TEMP ERR"

echo
echo "=== BG 의 cpu_temp_below_max — chk_cpu_temp.sh 가 아무것도 안 할 값에서만 건너뛴다 (#286) ==="
t_extract_func "$PIM_BIN/BG_Check_for_pim.sh" cpu_temp_below_max "$WORK/f_temp" || exit 1
# shellcheck disable=SC1090,SC1091
source "$WORK/f_temp"
bg_file=$(sed -n 's/^CPU_TEMP_FILE="\(.*\)"$/\1/p' "$PIM_BIN/BG_Check_for_pim.sh")
bg_max=$(sed -n 's/^CPU_TEMP_MAX=\([0-9][0-9]*\)$/\1/p' "$PIM_BIN/BG_Check_for_pim.sh")
sc_file=$(sed -n 's/^THERMAL_TEMP_FILE="\(.*\)"$/\1/p' "$PIM_BIN/chk_cpu_temp.sh")
sc_max=$(sed -n 's/^MAX_CPU_TEMP=\([0-9][0-9]*\)$/\1/p' "$PIM_BIN/chk_cpu_temp.sh")
if [ -n "$bg_file" ] && [ -n "$bg_max" ]; then
    t_eq "센서 파일·한계가 chk_cpu_temp.sh 와 같다" "$bg_file/$bg_max" "$sc_file/$sc_max"
else
    t_bad "BG 의 CPU_TEMP_FILE·CPU_TEMP_MAX 를 찾지 못했다"
fi
# shellcheck disable=SC2034  # 위에서 source 한 cpu_temp_below_max 가 읽는다
CPU_TEMP_FILE="$WORK/temp_in" CPU_TEMP_MAX=$bg_max
# $1=센서 값("-"면 파일 없음). 결과: BG 가 건너뛰면 S, 스크립트를 부르면 C
temp_pick() {
    rm -f "$WORK/temp_in"
    [ "$1" = "-" ] || printf '%s\n' "$1" > "$WORK/temp_in"
    if cpu_temp_below_max 2>"$WORK/temp_err"; then printf S; else printf C; fi
}
picks=""
for v in 58000 84999 85000 95000 -5000 0 "" - 085000 -0 " 65000" 999999999 1000000000 abc; do
    picks="$picks$(temp_pick "$v")"
done
t_eq "건너뛸 값과 스크립트에 맡길 값" "$picks" "SSCCSSCCCCCCCC"
temp_pick 085000 > /dev/null
t_eq "선행 0 값에서 산술 오류를 내지 않는다(stderr)" "$(< "$WORK/temp_err")" ""
printf '65000\n' > "$WORK/temp_in"; : > "$CALLS"
strict cpu_temp_below_max
t_eq "65도: 건너뛰고 띄운 명령 없음" "$RC/$(calls)" "0/"
# 건너뛴 값이면 스크립트도 아무것도 하지 않고 끝나야 한다(exit 0, 표시 없음, /tmp/temp 를 안 씀).
skip_bad=0
for v in 58000 84999 -5000 0 -999999999 1 84000; do
    [ "$(temp_pick "$v")" = S ] || continue
    rm -f "$FLAGS"/err_* "$WORK/last_temp"; : > "$CALLS"
    run_script "$WORK/cpu.sh"
    if [ "$RC/$(flag_state err_cpu_temp.log)/$([ -e "$WORK/last_temp" ] && echo Y || echo N)" != "0/N/N" ]; then
        skip_bad=$((skip_bad + 1)); echo "    다름: [$v] $RC"
    fi
done
: > "$CALLS"; rm -f "$FLAGS"/err_*
t_eq "건너뛴 값마다 스크립트도 아무 일 없이 끝난다(다른 건수)" "$skip_bad" "0"

echo
echo "=== chk_voltage.sh — 판정(20.4 초과 27.6 미만)과 띄운 명령 ==="
mk_copy "$PIM_BIN/chk_voltage.sh" "$WORK/volt.sh" "MCP_TRUST_TOOL=\"$STUB/mcp_trust_test\"" \
    -e "s#^FLAG_PATH=\"/tmp\"#FLAG_PATH=\"$FLAGS\"#" \
    -e "s#^MCP_TRUST_TOOL=.*#MCP_TRUST_TOOL=\"$STUB/mcp_trust_test\"#"
# $1=도구가 내는 첫 줄 $2=기대 rc/표시
volt_case() {
    rm -f "$FLAGS"/err_*; : > "$CALLS"
    printf '%s\n' "$1" > "$WORK/volt_in"
    run_script "$WORK/volt.sh"
    t_eq "[$1]" "$RC/$(flag_state err_voltage.log)" "$2"
}
volt_case "Power voltage : 22.8211" "0/N"
t_eq "정상일 때 띄운 명령은 전압 도구 하나" "$(calls)" "mcp_trust_test*1"
volt_case "Power voltage : 20.4000" "1/Y"
volt_case "Power voltage : 20.4001" "0/N"
volt_case "Power voltage : 20.3999" "1/Y"
volt_case "Power voltage : 27.6000" "1/Y"
volt_case "Power voltage : 27.5999" "0/N"
volt_case "Power voltage : 27.6001" "1/Y"
volt_case "Power voltage : 0.0000" "1/Y"
volt_case "Power voltage : 100.0000" "1/Y"
volt_case "Power voltage : 09.5000" "1/Y"
volt_case "Power voltage : 24" "0/N"
volt_case "Power voltage : 24.5" "0/N"
volt_case "Power voltage : -1.0000" "1/Y"
volt_case "failed mcp_read_all_ch" "1/Y"
volt_case "" "1/Y"
volt_case "Power voltage :" "1/Y"
volt_case "Power voltage : 22.8211 : 30.0000" "0/N"
volt_case "Power voltage : 1234567890.0000" "1/Y"
# voltage 줄이 둘이면 값이 두 줄이 되어 예전처럼 오류다(앞 줄이 비어 있어도 마찬가지다).
rec_fake mcp_trust_test "printf 'Power voltage :\\nPower voltage : 22.8211\\n'"
rm -f "$FLAGS"/err_*; run_script "$WORK/volt.sh"
t_eq "[빈 voltage 줄 + 정상 voltage 줄]" "$RC/$(flag_state err_voltage.log)" "1/Y"
rec_fake mcp_trust_test "printf 'Power voltage : 22.8211\\nPower voltage : 22.9000\\n'"
rm -f "$FLAGS"/err_*; run_script "$WORK/volt.sh"
t_eq "[정상 voltage 줄 둘]" "$RC/$(flag_state err_voltage.log)" "1/Y"
rec_fake mcp_trust_test "IFS= read -r v < \"$WORK/volt_in\"; printf '%s\\nPower current : 0.4192\\n' \"\$v\""
# 문턱값은 volt_min·volt_max 한 곳에서만 정한다 — 바꾸면 소수 자릿수와 무관하게 같이 움직여야 한다.
sed -e 's/^volt_min=20.4$/volt_min=21.0/' "$WORK/volt.sh" > "$WORK/volt21.sh"
grep -q '^volt_min=21.0$' "$WORK/volt21.sh" || { echo "volt_min 치환 실패" >&2; exit 1; }
for v in 20.5000 20.5 20.50; do
    printf 'Power voltage : %s\n' "$v" > "$WORK/volt_in"; rm -f "$FLAGS"/err_*
    run_script "$WORK/volt21.sh"
    t_eq "volt_min 을 21.0 으로 바꾸면 $v 는 오류" "$RC/$(flag_state err_voltage.log)" "1/Y"
done
printf 'Power voltage : 19.0000\n' > "$WORK/volt_in"; rm -f "$FLAGS"/err_*
run_script "$WORK/volt.sh"
ts_check "전압 오류 표시의 시각 형식" "$FLAGS/err_voltage.log" " VOLTAGE ERR"
rm -f "$FLAGS"/err_*; : > "$CALLS"

echo
echo "=== chk_sd_mount.sh / chk_eth1.sh — 띄운 명령 ==="
mkdir -p "$WORK/sd/test"
mk_copy "$PIM_BIN/chk_sd_mount.sh" "$WORK/sd.sh" "folder=$WORK/sd/test" \
    -e "s#^FLAG_PATH=\"/tmp\"#FLAG_PATH=\"$FLAGS\"#" \
    -e "s#^folder=/mnt/sd_cam/test#folder=$WORK/sd/test#" \
    -e "s#^PROC_MOUNTS=/proc/mounts#PROC_MOUNTS=$WORK/mounts#"
grep -qxF "PROC_MOUNTS=$WORK/mounts" "$WORK/sd.sh" || { echo "치환 실패: chk_sd_mount.sh — PROC_MOUNTS" >&2; exit 1; }
# 마운트 확인은 df 없이 마운트 표의 첫 칸을 본다(#286). 이름이 앞부분만 같은 장치는 마운트가 아니다.
printf '%s\n' "sysfs /sys sysfs rw 0 0" "/dev/mmcblk1p10 /mnt/other vfat rw 0 0" > "$WORK/mounts"
run_script "$WORK/sd.sh"
t_eq "SD 장치가 마운트 표에 없음(비슷한 이름만): 오류와 기록 한 줄" "$RC/$(flag_state err_sdcard.log)/$(calls)" "1/Y/logger*1"
rm -f "$FLAGS"/err_* "$WORK/mounts"
run_script "$WORK/sd.sh"
t_eq "마운트 표를 못 읽음: 오류와 기록 한 줄" "$RC/$(flag_state err_sdcard.log)/$(calls)" "1/Y/logger*1"
rm -f "$FLAGS"/err_*
printf '%s\n' "sysfs /sys sysfs rw 0 0" "/dev/mmcblk1p10 /mnt/other vfat rw 0 0" "/dev/mmcblk1p1 $WORK/sd vfat rw,dirsync 0 0" > "$WORK/mounts"
run_script "$WORK/sd.sh"
t_eq "SD 정상: 마운트 확인은 띄운 명령 없이, 시험 파일 rm" "$RC/$(flag_state err_sdcard.log)/$(calls)" "0/N/rm*1"
[ -e "$WORK/sd/test/sd_write_test" ] && t_bad "SD 쓰기 시험 파일이 남았다" || t_ok "SD 쓰기 시험 파일을 만들었다 지운다"
printf keep > "$WORK/sd/target"; ln -s "$WORK/sd/target" "$WORK/sd/test/sd_write_test"
run_script "$WORK/sd.sh"
t_eq "쓰기 시험은 이미 있던 파일의 내용을 비우지 않는다" "$RC/$(< "$WORK/sd/target")" "0/keep"
: > "$CALLS"
chmod 555 "$WORK/sd/test"
run_script "$WORK/sd.sh"
if [ "$(id -u)" -eq 0 ]; then
    echo "  SKIP SD 쓰기 실패 분기 — root 로는 쓰기 실패를 만들 수 없다(통과 수에 넣지 않음)"; : > "$CALLS"
else
    t_eq "SD 에 못 쓰면 오류" "$RC/$(flag_state err_sdcard.log)/$(calls)" "1/Y/"
    ts_check "SD 오류 표시의 시각 형식" "$FLAGS/err_sdcard.log" " SDCARD MNT ERR"
fi
chmod 755 "$WORK/sd/test"; rm -f "$FLAGS"/err_*
mk_copy "$PIM_BIN/chk_eth1.sh" "$WORK/eth1.sh" "FLAG_PATH=\"$FLAGS\"" -e "s#^FLAG_PATH=\"/tmp\"#FLAG_PATH=\"$FLAGS\"#"
rm -f "$FLAGS/ping_err_cnt"
run_script "$WORK/eth1.sh" false 198.51.100.10 2
t_eq "이더넷 ping 꺼짐, 지울 상태 파일 없음: 띄운 명령 없음" "$RC/$(calls)" "0/"
echo 3 > "$FLAGS/ping_err_cnt"; : > "$FLAGS/err_eth1.log"
run_script "$WORK/eth1.sh" false 198.51.100.10 2
t_eq "이더넷 ping 꺼짐, 상태 파일 있음: rm 한 번으로 둘 다 지운다" \
     "$RC/$(flag_state ping_err_cnt)$(flag_state err_eth1.log)/$(calls)" "0/NN/rm*1"
ln -s "$WORK/nowhere" "$FLAGS/err_eth1.log"
run_script "$WORK/eth1.sh" false 198.51.100.10 2
[ -L "$FLAGS/err_eth1.log" ] && left=Y || left=N
t_eq "이더넷 ping 꺼짐, 끊긴 링크만 있음: 지운다" "$RC/$left/$(calls)" "0/N/rm*1"
run_script "$WORK/eth1.sh" true 198.51.100.10 0; : > "$CALLS"
ts_check "이더넷 오류 표시의 시각 형식" "$FLAGS/err_eth1.log" " ETH1 198.51.100.10 PING ERR"
rm -f "$FLAGS"/err_* "$FLAGS/ping_err_cnt"

echo
echo "=== chk_wifi.sh — PCI 장치를 lspci 없이 찾는다 ==="
t_extract_func "$PIM_BIN/chk_wifi.sh" pci_find_marvell "$WORK/f_pci" || exit 1
# shellcheck disable=SC1090,SC1091
source "$WORK/f_pci"
PCI_DEVICES_DIR="$WORK/pci"
# $1=설명 $2=기대 rc/PCI_FIND 나머지=제조사 ID 들
pci_case() {
    local d="$1" want="$2" i=0 v; shift 2
    rm -rf "$WORK/pci"; mkdir -p "$WORK/pci"
    for v in "$@"; do mkdir -p "$WORK/pci/0000:0$i:00.0"; echo "$v" > "$WORK/pci/0000:0$i:00.0/vendor"; i=$((i + 1)); done
    strict pci_find_marvell
    t_eq "$d" "$RC/$PCI_FIND/$(calls)" "$want"
}
pci_case "WiFi 모듈(0x1b4b)이 있음" "0/Marvell Technology/" 0x16c3 0x1b4b
pci_case "제조사 0x11ab 도 같은 이름" "0/Marvell Technology/" 0x11ab
pci_case "브리지만 있음" "1//" 0x16c3
pci_case "같은 제조사 장치가 둘이면 두 줄(예전 grep -o 와 같다)" $'0/Marvell Technology\nMarvell Technology/' 0x1b4b 0x1b4b
pci_case "PCI 장치 없음" "1//"
mkdir -p "$WORK/shared_v"
printf '{\n  "ETC": {\n    "wifi_signal_check": "n",\n    "wifi_test_ip_addr": "198.51.100.1"\n  }\n}\n' > "$WORK/shared_v/edgeconf_pim.json"
mk_copy "$PIM_BIN/chk_wifi.sh" "$WORK/wifi.sh" "PCI_DEVICES_DIR=\"$WORK/pci\"" \
    -e "s#^FLAG_PATH=\"/tmp\"#FLAG_PATH=\"$FLAGS\"#" \
    -e "s#/root/shared_v/#$WORK/shared_v/#" \
    -e "s#^PCI_DEVICES_DIR=.*#PCI_DEVICES_DIR=\"$WORK/pci\"#"
grep -qF "$WORK/shared_v/" "$WORK/wifi.sh" || { echo "chk_wifi 설정 경로 치환 실패" >&2; exit 1; }
rm -rf "$WORK/pci"; mkdir -p "$WORK/pci/0000:01:00.0"; echo 0x1b4b > "$WORK/pci/0000:01:00.0/vendor"
run_script "$WORK/wifi.sh"
t_eq "WiFi 연결됨: 표시와 띄운 명령" "$RC/$(flag_state wifi_connected.log)$(flag_state err_wifi.log)/$(calls)" \
     "0/YN/awk*1 cat*1 cut*2 grep*1 ifconfig*1 iw*1 logger*1 tr*2"
ts_check "WiFi 연결 표시의 시각 형식과 IP" "$FLAGS/wifi_connected.log" " 10.0.0.2"
rm -f "$FLAGS"/wifi_connected.log "$FLAGS"/err_*; : > "$CALLS"
rec_fake iw 'echo "phy#0"; echo "	Unnamed/non-netdev interface"; echo "		type P2P-device"; echo "	Interface p2p-dev-wlp1s0"; echo "	Interface wlp1s0"'
run_script "$WORK/wifi.sh"
t_eq "iw dev 에 이름이 두 번 나오면 예전처럼 오류" "$RC/$(flag_state wifi_connected.log)$(flag_state err_wifi.log)/$(calls)" "0/NY/iw*1 logger*1"
rec_fake iw 'echo "phy#0"; echo "	Interface wlp1s0"'
rm -f "$FLAGS"/wifi_connected.log "$FLAGS"/err_*
mkdir -p "$WORK/pci/0000:01:00.1"; echo 0x1b4b > "$WORK/pci/0000:01:00.1/vendor"
run_script "$WORK/wifi.sh"
t_eq "같은 제조사 PCI 장치가 둘이면 예전처럼 오류" "$RC/$(flag_state wifi_connected.log)$(flag_state err_wifi.log)/$(calls)" "0/NY/logger*1 sleep*2"
rm -rf "$WORK/pci/0000:01:00.1"
rm -f "$FLAGS"/wifi_connected.log "$FLAGS"/err_*; echo 0x16c3 > "$WORK/pci/0000:01:00.0/vendor"
run_script "$WORK/wifi.sh"
t_eq "WiFi 모듈이 PCI 에 없음: 두 번 더 찾아보고 오류" "$RC/$(flag_state err_wifi.log)/$(calls)" "0/Y/logger*1 sleep*2"
rm -f "$FLAGS"/err_*

echo
echo "=== chk_cam_connect.sh — 정상일 때 띄운 명령과 CTRL3 값 추출 ==="
mk_copy "$PIM_BIN/chk_cam_connect.sh" "$WORK/conn.sh" "FLAG_PATH=\"$FLAGS\"" -e "s#^FLAG_PATH=\"/tmp\"#FLAG_PATH=\"$FLAGS\"#"
rm -rf "$STATE_DIR"
run_script "$WORK/conn.sh" 10; : > "$CALLS"     # 첫 실행은 상태 폴더를 만들고 정상 기록(debug·notice)을 남긴다
run_script "$WORK/conn.sh" 10
t_eq "ch1·ch3 정상, 같은 상태의 다음 바퀴: 버스마다 읽기 한 번, debug 줄은 다시 쓰지 않는다(#286)" \
     "$RC/$(cam_flag_count)/$(calls)" "0/0/i2ctransfer*2"
rec_fake i2ctransfer 'echo "Error: Read failed" >&2; exit 1'
run_script "$WORK/conn.sh" 10; : > "$CALLS"; rm -f "$FLAGS"/err_*
rec_fake i2ctransfer 'echo 0xda'
run_script "$WORK/conn.sh" 10
t_eq "오류 뒤 정상으로 돌아오면 debug 줄을 다시 쓴다" "$RC/$(cam_flag_count)/$(calls)" "0/0/i2ctransfer*2 logger*2"
export OK_NOTICE_INTERVAL_SEC=0
run_script "$WORK/conn.sh" 10
t_eq "간격이 지나면 같은 상태라도 다시 쓴다(간격 0: debug·notice 각 버스)" "$RC/$(calls)" "0/cat*2 i2ctransfer*2 logger*4 tr*2"
unset OK_NOTICE_INTERVAL_SEC
rm -rf "$STATE_DIR"
run_script "$WORK/conn.sh" 2
t_eq "ch1 만(ch2·ch3 쌍은 꺼짐), 첫 바퀴: 꺼진 버스는 읽지 않고 debug·notice·disable 한 줄씩" \
     "$RC/$(calls)" "0/cat*1 i2ctransfer*1 logger*3 mkdir*1 tr*1"
run_script "$WORK/conn.sh" 2
t_eq "ch1 만, 다음 바퀴: 읽기 한 번뿐(disable 줄도 다시 쓰지 않는다)" "$RC/$(calls)" "0/i2ctransfer*1"
printf 'ok 0189\n' > "$STATE_DIR/bus_log_state_2"
run_script "$WORK/conn.sh" 2
t_eq "상태 파일 시각에 선행 0 이 있으면 산술 오류 없이 다시 쓴다" "$RC/$(cam_flag_count)/$(calls)" "0/0/i2ctransfer*1 logger*1"
[[ $(< "$STATE_DIR/bus_log_state_2") =~ ^ok\ [1-9][0-9]*$ ]] && fixed=Y || fixed=N
t_eq "그 뒤 상태 파일을 새 시각으로 고친다" "$fixed" "Y"
rm -rf "$STATE_DIR"
t_extract_func "$PIM_BIN/chk_cam_connect.sh" parse_ctrl3 "$WORK/f_parse" || exit 1
# 예전 추출식(grep -oE … | head -1)을 기준으로 삼아 같은 토큰을 뽑는지 대조한다.
(
    CTRL3_VALID_MASK=0x3e; BIT_LOCKED=0x08; BIT_ERROR=0x04; BIT_CMU=0x02
    # shellcheck disable=SC1090,SC1091
    source "$WORK/f_parse"
    bad=0
    for s in "0xda" "0XDA" "0x1a 0xff" "Error: Read failed" "" "x0x3a" $'warn\n0x3a\n0x12' "0x" "00x0g" "0xfa trailing"; do
        want=$(printf '%s' "$s" | grep -oE '0[xX][0-9a-fA-F]+' | head -1)
        if parse_ctrl3 "$s"; then got_rc=0; else got_rc=1; fi
        if [ -n "$want" ]; then
            val=$(( want & CTRL3_VALID_MASK )); want_mode=$(( (val >> 4) & 0x3 )); want_rc=0
        else
            want_mode=0; want_rc=1
        fi
        [ "$got_rc/$ctrl3_mode" = "$want_rc/$want_mode" ] || { bad=$((bad + 1)); printf '    다름: [%s] 지금 %s/%s 기준 %s/%s\n' "$s" "$got_rc" "$ctrl3_mode" "$want_rc" "$want_mode"; }
    done
    echo "$bad"
) > "$WORK/parse_out"
t_eq "CTRL3 토큰 추출이 예전 식과 같다(10가지 입력, 다른 건수)" "$(tail -1 "$WORK/parse_out")" "0"
rec_fake i2ctransfer 'echo "Error: Read failed" >&2; exit 1'
rm -f "$FLAGS"/err_*; run_script "$WORK/conn.sh" 10; : > "$CALLS"
ts_check "카메라 오류 표시의 시각 형식" "$FLAGS/err_cam1.log" " CAM1 ERR"
rm -f "$FLAGS"/err_*; rm -rf "$STATE_DIR"

echo
echo "=== 바꾼 스크립트에 절대 경로로 부르는 감시 대상 명령이 없다 ==="
abs=$(grep -nE '(^|[^[:alnum:]_./-])/(usr/)?s?bin/(date|basename|bc|cat|tr|grep|head|cut|awk|touch|mkdir|rm|pgrep|lspci|df|sleep)([^[:alnum:]_-]|$)' \
    "$PIM_BIN/BG_Check_for_pim.sh" "$PIM_BIN/chk_wifi.sh" "$PIM_BIN/chk_cam_connect.sh" "$PIM_BIN/chk_cpu_temp.sh" \
    "$PIM_BIN/chk_sd_mount.sh" "$PIM_BIN/chk_eth1.sh" "$PIM_BIN/chk_voltage.sh" "$PIM_LIB/cam_state.sh" || true)
t_eq "절대 경로 호출 줄 수" "$(printf '%s' "$abs" | grep -c .)" "0"

echo
echo "=== BG 루프가 서브셸·헬퍼 없이 부르는 줄 (#286) ==="
# 명령 치환 서브셸과 헬퍼 생략은 위 스텁 기록에 보이지 않으므로 줄 모양으로 고정한다.
BGF="$PIM_BIN/BG_Check_for_pim.sh"
t_eq "drv_ready_mask 를 명령 치환 없이 부른다" \
     "$(grep -cxE '[[:space:]]*drv_ready_mask' "$BGF")/$(grep -c '\$(drv_ready_mask)' "$BGF")" "1/0"
t_eq "err_cam_chs 를 명령 치환 없이 부른다" \
     "$(grep -cxE '[[:space:]]*err_cam_chs' "$BGF")/$(grep -c '\$(err_cam_chs)' "$BGF")" "1/0"
t_eq "온도는 미리 보고 필요할 때만 chk_cpu_temp.sh 를 띄운다" \
     "$(grep -cxF '    cpu_temp_below_max || /opt/pim/bin/chk_cpu_temp.sh 2>/dev/null' "$BGF")/$(grep -cxF '    /opt/pim/bin/chk_cpu_temp.sh 2>/dev/null' "$BGF")" "1/0"

t_summary "점검 루프 외부 명령"
