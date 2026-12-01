#!/bin/bash
# shellcheck disable=SC2034  # 아래에서 정하는 변수는 떼어 낸 함수와 줄이 읽는다
# 감시 데몬(chk_cam_operate.sh)이 평상시 바퀴에서 값을 읽으려고 띄우던 외부 명령을 고정한다 (#274)
# 사용법: bash test/cam_link/monitor_read_fork_test.sh
#
# 데몬은 약 2.4초마다 한 바퀴 돈다. 바퀴마다 끊김 표시(bg_chk_flag.bin)·드라이버 link_status 두 개·
# 시작 마커를 `cat | tr -d '\n'` 로 읽고, 지울 것이 없어도 `rm -f` 를 두 번 띄웠다(보드 실측: 한 바퀴의
# 자식 CPU 255ms 가운데 약 60ms). 이 테스트는 그 네 곳이
#   1) 예전과 같은 값을 내고(없는 파일·빈 파일·여러 줄·숫자가 아닌 값 포함)
#   2) 평상시에는 외부 명령을 하나도 띄우지 않으며
#   3) 지울 파일이 있을 때는 예전처럼 지운다
# 는 것을 본다. 수정 전 코드에서는 2)가 실패한다.
#
# 방법: 대상 코드를 PATH 가 스텁 디렉터리 하나뿐인 서브셸에서 돌린다. 스텁은 이름을 기록하고 진짜
# 명령을 실행한다. 스텁이 없는 명령은 command_not_found_handle 이 "?이름" 으로 기록한다.
# 한계: exec 가 없는 서브셸 fork(명령 치환)는 여기서 보이지 않는다.
source "$(dirname "$0")/lib.sh"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
STUB="$WORK/stub"; CALLS="$WORK/calls"
mkdir -p "$STUB"
SRC="$PIM_BIN/chk_cam_operate.sh"

for name in cat tr rm; do
    real=$(type -P "$name") || { echo "이 테스트에는 $name 이 필요하다" >&2; exit 1; }
    printf '#!/bin/sh\necho %s >> "%s"\nexec "%s" "$@"\n' "$name" "$CALLS" "$real" > "$STUB/$name"
    chmod +x "$STUB/$name"
done
printf 'command_not_found_handle() { echo "?$1" >> "%s"; return 127; }\n' "$CALLS" > "$WORK/env.sh"

# 기록된 호출을 "이름*횟수 …" 로 내고 기록을 비운다(cat·rm·tr 순, 그 밖의 이름은 뒤에).
calls() {
    local line name out="" n
    declare -A cnt=()
    if [ -e "$CALLS" ]; then
        while IFS= read -r line; do cnt[$line]=$(( ${cnt[$line]:-0} + 1 )); done < "$CALLS"
    fi
    for name in cat rm tr; do
        n=${cnt[$name]:-0}
        [ "$n" -gt 0 ] && out="$out${out:+ }$name*$n"
        unset "cnt[$name]"
    done
    for name in "${!cnt[@]}"; do out="$out${out:+ }$name*${cnt[$name]}"; done
    : > "$CALLS"
    printf '%s' "$out"
}

t_extract_func "$SRC" read_driver_disconnect "$WORK/f_drv" || exit 1
t_extract_func "$SRC" get_cam_disconnect_flag "$WORK/f_flag" || exit 1
t_extract_func "$SRC" maybe_init_cam_on_disconnect "$WORK/f_maybe" || exit 1
# 시작 마커 읽기는 메인 루프 안의 줄이다. 표지 주석과 그 값을 쓰는 if 사이의 실행 줄만 떼어 낸다.
awk '/^    #if \[ -e "\$FILE_" \]; then$/ { p = 1; next }
     /^\tif \[ -n "\$startTime"/ { exit }
     p && !/^[[:space:]]*#/ { print }' "$SRC" > "$WORK/f_marker"
grep -q 'startTime=' "$WORK/f_marker" || { echo "시작 마커 읽기 줄을 떼어 내지 못했다($SRC)" >&2; exit 1; }
bash -n "$WORK/f_marker" || { echo "떼어 낸 시작 마커 읽기 줄이 문법 오류다" >&2; exit 1; }

L2="$WORK/link2"; L1="$WORK/link1"; BG="$WORK/bg_flag"; MK="$WORK/marker"
fx_clear() { rm -rf "$L2" "$L1" "$BG" "$MK"; }

# 대상 코드를 스텁 PATH 에서 돌려 "drv=[…] flag=[…] marker=[…]" 를 낸다.
read_all() {
    (
        PATH="$STUB"
        # shellcheck disable=SC1090,SC1091
        source "$WORK/env.sh"; source "$WORK/f_drv"; source "$WORK/f_flag"
        SYSFS_LINK_I2C2="$L2"; SYSFS_LINK_I2C1="$L1"; BG_FLAG_FILE="$BG"; FILE_="$MK"
        startTime=before
        drv=$(read_driver_disconnect); flag=$(get_cam_disconnect_flag)
        # shellcheck disable=SC1090,SC1091
        source "$WORK/f_marker"
        printf 'drv=[%s] flag=[%s] marker=[%s]' "$drv" "$flag" "$startTime"
    ) 2>&1
}
# $1=설명 $2=기대 값. 값과 함께 외부 명령이 하나도 뜨지 않았는지 본다.
t_read() {
    : > "$CALLS"
    t_eq "$1" "$(read_all)" "$2"
    t_eq "$1: 띄운 외부 명령" "$(calls)" ""
}

echo "=== 읽은 값과 띄운 명령 ==="
fx_clear
t_read "파일 넷 다 없음" "drv=[0] flag=[0] marker=[]"
fx_clear; printf '0\n' > "$L2"; printf '0\n' > "$L1"; printf '0' > "$BG"; : > "$MK"
t_read "평상시(값 0, 빈 마커)" "drv=[0] flag=[0] marker=[]"
fx_clear; printf '3\n' > "$L2"; printf '4\n' > "$L1"; printf '15\n' > "$BG"; printf '2026-12-02 00:30:00\n' > "$MK"
t_read "끊김 값과 마커" "drv=[7] flag=[15] marker=[2026-12-02 00:30:00]"
fx_clear; printf -- '-1\n' > "$L2"; printf '2\n' > "$L1"; printf '31' > "$BG"; printf '2026-12-02 00:30:00' > "$MK"
t_read "음수는 0, 플래그는 아래 네 비트, 개행 없는 마커" "drv=[2] flag=[15] marker=[2026-12-02 00:30:00]"
fx_clear; printf '1\n2\n' > "$L2"; printf '\n' > "$L1"; printf '7\n\n' > "$BG"; printf 'a\nb\n' > "$MK"
t_read "여러 줄은 이어 붙인다(예전 tr -d 와 같음)" "drv=[12] flag=[7] marker=[ab]"
fx_clear; printf ' 5 \n' > "$L2"; printf 'x\n' > "$L1"; printf 'abc\n' > "$BG"; printf '  \n' > "$MK"
t_read "공백은 그대로 두고 숫자가 아닌 플래그는 0" "drv=[5] flag=[0] marker=[  ]"
fx_clear; printf '8' > "$L2"; printf '0x2\n' > "$BG"; printf '12 34\n' > "$MK"
t_read "한쪽 링크 파일만 있음, 16진 꼴 플래그는 0" "drv=[8] flag=[0] marker=[12 34]"
fx_clear; : > "$L2"; : > "$L1"; : > "$BG"; : > "$MK"
t_read "빈 파일 넷" "drv=[0] flag=[0] marker=[]"
fx_clear; mkdir "$L2" "$BG" "$MK"
t_read "파일 자리에 폴더" "drv=[0] flag=[0] marker=[]"
# NUL 은 예전(명령 치환)처럼 건너뛴다. read -d '' 로 읽으면 첫 NUL 에서 끊겨 값이 달라진다.
fx_clear; printf '1\0002\n' > "$L2"; printf '10\n' > "$L1"; printf '\0003' > "$BG"; printf '2026\000-12\n' > "$MK"
t_read "NUL 바이트는 건너뛴다, 두 자리 값은 다 읽는다" "drv=[14] flag=[3] marker=[2026-12]"
fx_clear

echo "=== 끊김 이력 지우기(maybe_init_cam_on_disconnect 의 회복 분기) ==="
STATE="$WORK/state"; RFLAG="$WORK/reboot.flag"
# $1=설명 $2=준비(none|state|flag|both|dangling) $3=기대 "rc=… state=… flag=… cleared=…" $4=기대 호출
t_clear() {
    local out
    rm -f "$STATE" "$RFLAG"; : > "$CALLS"
    case "$2" in
        (state) printf '1,2' > "$STATE" ;;
        (flag) printf '1' > "$RFLAG" ;;
        (both) printf '1,2' > "$STATE"; printf '1' > "$RFLAG" ;;
        (dangling) ln -s "$WORK/no-such-target" "$STATE"; ln -s "$WORK/no-such-target" "$RFLAG" ;;
    esac
    out=$(
        PATH="$STUB"
        # shellcheck disable=SC1090,SC1091
        source "$WORK/env.sh"; source "$WORK/f_maybe"
        KEY=RST; tag=chk_cam_operate.sh
        DISCONNECT_INIT_CAM_STATE_FILE="$STATE"; DISCONNECT_REBOOT_FLAG="$RFLAG"
        get_cam_disconnect_flag() { echo 0; }
        read_driver_disconnect()  { echo 0; }
        disconnect_episode_open() { return 1; }     # 앱이 떠 있다 — 열린 episode 가 아니다
        cam_link_unmeasured()     { return 1; }     # BG 가 링크를 쟀다 — 회복으로 본다
        logger() { echo "LOG:$*"; }
        rc=0; maybe_init_cam_on_disconnect || rc=$?
        echo "rc=$rc"
    ) 2>&1
    local s=gone f=gone c=N
    { [ -e "$STATE" ] || [ -L "$STATE" ]; } && s=kept
    { [ -e "$RFLAG" ] || [ -L "$RFLAG" ]; } && f=kept
    grep -q 'disconnect state cleared' <<<"$out" && c=Y
    t_eq "$1" "$(grep -o 'rc=[0-9]*' <<<"$out") state=$s flag=$f cleared=$c" "$3"
    t_eq "$1: 띄운 외부 명령" "$(calls)" "$4"
}
t_clear "지울 것이 없음 → 아무것도 띄우지 않는다" none     "rc=1 state=gone flag=gone cleared=N" ""
t_clear "상태 파일만 있음 → 그것만 지운다"          state    "rc=1 state=gone flag=gone cleared=Y" "rm*1"
t_clear "재부팅 플래그만 있음 → 그것만 지운다"      flag     "rc=1 state=gone flag=gone cleared=N" "rm*1"
t_clear "둘 다 있음 → 둘 다 지운다"                 both     "rc=1 state=gone flag=gone cleared=Y" "rm*2"
t_clear "끊어진 심볼릭 링크도 지운다(rm -f 와 같음)" dangling "rc=1 state=gone flag=gone cleared=N" "rm*2"

echo "=== 스텁을 비켜 가는 호출이 없는가 ==="
# 절대 경로로 부른 명령은 PATH 스텁에 기록되지 않고, 명령 치환·프로세스 치환은 exec 없이도 fork 한다. 읽기 함수 둘과
# 시작 마커 읽기에 그런 꼴(줄 끝에서 열리는 $( 와 따옴표 친 절대 경로 포함)이 없어야 위 단언이 뜻을 갖는다.
# 한계: ( … ) 서브셸과 내장 명령끼리의 파이프는 이 검색식으로 가려내지 않는다($(( | )) 산술과 || 가 같은 글자를 쓴다).
t_eq "읽기 코드에 절대 경로 호출·명령 치환이 없다" \
    "$(cat "$WORK/f_drv" "$WORK/f_flag" "$WORK/f_marker" | grep -v -E '^[[:space:]]*#' | grep -c -E '\$\(([^(]|$)|`|[<>]\(|(^|[[:space:];|&("'"'"'])/[a-z]')" "0"

t_summary "감시 데몬의 읽기 경로"
