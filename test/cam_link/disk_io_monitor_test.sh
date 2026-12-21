#!/bin/bash
# 디스크 사용률 감시(chk_disk_io.sh)가 한 바퀴에 띄우는 외부 명령과 경고 판정을 고정한다 (#286)
# 사용법: bash test/cam_link/disk_io_monitor_test.sh
#
# chk_disk_io.sh 는 rc.local 이 띄워 약 4초마다(iostat 1초 표본 + sleep 3) 돈다. 예전에는 한 바퀴에
# awk 두 개와 mmcblk 장치마다 bc 하나를 띄웠다. 이제는 iostat 과 awk 하나만 띄운다. 무엇을 경고하는지와
# 경고 문구(18행의 $LINENO 포함)는 예전과 같아야 한다.
#
# 방법: PATH 를 스텁 디렉터리 하나로만 둔다. iostat 스텁은 보드(.6, sysstat 12.2.0)의 "iostat -x 1 2"
# 출력에서 사용률(마지막 칸)만 경계값으로 바꾼 고정 출력을 낸다. sleep 스텁은 첫 바퀴 끝에서 스크립트를
# 멈춘다. 스텁이 없는 명령은 command_not_found_handle 이 "?이름" 으로 기록한다.
source "$(dirname "$0")/lib.sh"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
STUB="$WORK/stub"; CALLS="$WORK/calls"; LOG="$WORK/logger"
mkdir -p "$STUB"
TIMEOUT=$(type -P timeout) || { echo "이 테스트에는 timeout 이 필요하다" >&2; exit 1; }
AWK_REAL=$(type -P awk) || { echo "이 테스트에는 awk 가 필요하다" >&2; exit 1; }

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
rec_real basename awk
rec_fake iostat "while IFS= read -r l; do printf '%s\\n' \"\$l\"; done < '$WORK/iostat.out'"
rec_fake logger "printf '%s\\n' \"\$*\" >> '$LOG'"
# 예전 스크립트를 돌릴 때만 불린다. "X >= Y" 한 줄을 받아 bc 처럼 1 또는 0 을 낸다.
rec_fake bc "read -r a op b; '$AWK_REAL' -v a=\"\$a\" -v b=\"\$b\" 'BEGIN { print (a + 0 >= b + 0) ? 1 : 0 }'"
# 첫 바퀴 끝의 sleep 에서 스크립트(이 스텁의 부모)를 멈춘다.
rec_fake sleep 'kill -TERM "$PPID"'

printf 'command_not_found_handle() { echo "?$1" >> "%s"; return 127; }\n' "$CALLS" > "$WORK/env.sh"

# 기록된 호출을 "이름*횟수 …" (이름순) 한 줄로 내고 기록을 비운다.
WATCH=(awk basename bc iostat logger sleep)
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

# 보드 출력 모양 그대로, 사용률만 바꿨다. 7행(첫 표본의 첫 장치)은 예전부터 건너뛰고, 8~10행(첫 표본의
# 나머지 장치)은 예전부터 검사한다. 숫자가 아닌 값(100,00)과 mmcblk 가 아닌 장치(sda)는 경고하지 않는다.
printf 'Linux 5.10.35-lts-5.10.y+g2fce14defc04 (pim-camera-v016) \t12/21/26 \t_aarch64_\t(4 CPU)\n' > "$WORK/iostat.out"
cat >> "$WORK/iostat.out" <<'EOF'

avg-cpu:  %user   %nice %system %iowait  %steal   %idle
           7.06    0.01    8.95    0.97    0.00   83.01

Device            r/s     rkB/s   rrqm/s  %rrqm r_await rareq-sz     w/s     wkB/s   wrqm/s  %wrqm w_await wareq-sz     d/s     dkB/s   drqm/s  %drqm d_await dareq-sz  aqu-sz  %util
mmcblk1          0.09      1.91     3.17  97.22    3.91    21.11    3.70    498.94     0.52  12.25   41.74   134.71    0.00      0.00     0.00   0.00    0.00     0.00    0.15   150.00
mmcblk2          0.39     21.81     0.11  22.21    0.71    55.77    3.66     32.45     3.15  46.27    0.91     8.87    0.00      0.00     0.00   0.00    0.00     0.00    0.00   100.50
mmcblk2boot0     0.00      0.00     0.00   0.00    1.79     4.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00   0.00
mmcblk2boot1     0.00      0.00     0.00   0.00    1.45     4.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00   0.00


avg-cpu:  %user   %nice %system %iowait  %steal   %idle
           4.65    0.00    6.60    0.00    0.00   88.75

Device            r/s     rkB/s   rrqm/s  %rrqm r_await rareq-sz     w/s     wkB/s   wrqm/s  %wrqm w_await wareq-sz     d/s     dkB/s   drqm/s  %drqm d_await dareq-sz  aqu-sz  %util
mmcblk1          0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00   112.80
mmcblk2          0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00   99.99
mmcblk2boot0     0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00   100.00
mmcblk2boot1     0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00   100,00
sda              0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00     0.00   0.00    0.00     0.00    0.00   120.00


EOF

echo "=== 한 바퀴: 경고 판정과 문구 ==="
RC=0
# 서브셸이 기다리게 해(exit 를 붙여 exec 로 바뀌지 않게) 신호로 끝난 작업의 "Terminated" 알림을 버린다.
( "$TIMEOUT" 10 env PATH="$STUB" BASH_ENV="$WORK/env.sh" /bin/bash "$PIM_BIN/chk_disk_io.sh" > /dev/null 2>&1; exit $? ) 2> /dev/null || RC=$?
t_eq "첫 바퀴 끝의 sleep 에서 멈췄다(124 면 시간 초과)" "$RC" "143"
expected="-p local0.info [DSK][chk_disk_io.sh:5] start
-p local0.warn [DSK][chk_disk_io.sh:18] Disk I/O utilization for mmcblk2 is 100.50%
-p local0.warn [DSK][chk_disk_io.sh:18] Disk I/O utilization for mmcblk1 is 112.80%
-p local0.warn [DSK][chk_disk_io.sh:18] Disk I/O utilization for mmcblk2boot0 is 100.00%"
got=""
[ -e "$LOG" ] && got=$(< "$LOG")
t_eq "logger 로 남긴 줄(시작 1 + 경고 3)" "$got" "$expected"

echo
echo "=== 한 바퀴에 띄운 외부 명령 ==="
t_eq "명령 이름*횟수 (bc 없음, awk 하나)" "$(calls)" "awk*1 basename*1 iostat*1 logger*4 sleep*1"

echo
echo "=== 감시 대상 명령을 절대 경로로 부르지 않는다 ==="
abs=$(grep -nE '(^|[^[:alnum:]_./-])/(usr/)?s?bin/(awk|basename|bc|iostat|logger|sleep)([^[:alnum:]_-]|$)' \
    "$PIM_BIN/chk_disk_io.sh" || true)
t_eq "절대 경로 호출 줄 수" "$(printf '%s' "$abs" | grep -c .)" "0"

t_summary "디스크 사용률 감시"
