#!/bin/bash
source /opt/pim/lib/cam_state.sh
source /opt/pim/lib/cam_start_policy.sh

FLAG_PATH="/tmp"
tag=$(basename "$0")
result=0
delay=25
i=0
# bg_cam_err_streak는 cam_state/streak로 통합됨
PIM_CAMERA_RUNTIME_JSON="${PIM_CAMERA_RUNTIME_JSON:-/run/pim-camera/config/pim_runtime.json}"
PIM_CHK_ETH1="${PIM_CHK_ETH1:-/opt/pim/bin/chk_eth1.sh}"
# chk_cpu_temp.sh 와 같은 센서 파일·한계(도). 그 스크립트의 THERMAL_TEMP_FILE·MAX_CPU_TEMP 와 갈라지면
# 안 된다 — test/cam_link/check_loop_fork_test.sh 가 두 값을 대조한다.
CPU_TEMP_FILE="/sys/devices/virtual/thermal/thermal_zone0/temp"
CPU_TEMP_MAX=85

config_invalid() {
    logger -p local0.err "[CHK][$tag:$LINENO] CONFIG_INVALID: $PIM_CAMERA_RUNTIME_JSON" 2>/dev/null
    echo "CONFIG_INVALID: $PIM_CAMERA_RUNTIME_JSON" >&2
    exit 64
}

command -v jq >/dev/null 2>&1 || config_invalid
runtime_json=$(<"$PIM_CAMERA_RUNTIME_JSON") || config_invalid
#cam_ch0=$(jq '.VHL_CAM.i2c2.ch0.enable' "$FILE_JSON")
#cam_ch1=$(jq '.VHL_CAM.i2c2.ch1.enable' "$FILE_JSON")
#cam_ch2=$(jq '.VHL_CAM.i2c1.ch2.enable' "$FILE_JSON")
#cam_ch3=$(jq '.VHL_CAM.i2c1.ch3.enable' "$FILE_JSON")
runtime_values=$(jq -er '
    def boolean_or($default):
        (. // $default) | if type == "boolean" then tostring else error("expected boolean") end;
    def string_or($default):
        (. // $default) | if type == "string" then . else error("expected string") end;
    def nonnegative_integer_or($default):
        (. // $default)
        | if type == "number" and . >= 0 and floor == .
          then tostring else error("expected nonnegative integer") end;
    if type != "object" or
       (.VHL_CAM | type) != "object" or
       (.NETWORK | type) != "object" or
       (.NETWORK.ETH1 | type) != "object" or
       (.ORD | type) != "object" or
       (.VCM | type) != "object"
    then error("invalid camera runtime")
    else [
        (.VHL_CAM.i2c2.ch0.enable | boolean_or(false)),
        (.VHL_CAM.i2c2.ch1.enable | boolean_or(false)),
        (.VHL_CAM.i2c1.ch2.enable | boolean_or(false)),
        (.VHL_CAM.i2c1.ch3.enable | boolean_or(false)),
        (.VHL_CAM.vhl_name | string_or("VD3001")),
        (.VHL_CAM.tmp_path | string_or("/dev/shm")),
        (.VHL_CAM.muxer | string_or("mp4")),
        (.ETC.camera_startup_grace_sec
            | if . == null then "" else nonnegative_integer_or(0) end),
        (.ETC.init_cooldown_sec | nonnegative_integer_or(40)),
        (.NETWORK.ETH1.ping_check_enable | boolean_or(false)),
        (.NETWORK.ETH1.client_ip_addr | string_or("199.10.100.20")),
        (.NETWORK.ETH1.ping_max_fail_count | nonnegative_integer_or(2))
    ]
    | if any(.[]; contains("\u001f"))
      then error("runtime value contains field delimiter")
      else join("\u001f") end
    end
' <<<"$runtime_json") || config_invalid
# camera_startup_grace_sec·init_cooldown_sec 는 더 읽지 않는다(#214). 위 jq 의 값 검증은 남겨, 잘못된 값이면
# 지금처럼 CONFIG_INVALID 로 끝나게 하고 그 두 자리는 _ 로 버린다.
IFS=$'\x1f' read -r \
    cam_ch0 cam_ch1 cam_ch2 cam_ch3 vhl_name tmp_path muxer \
    _ _ \
    ping_check_enable test_ip max_cnt <<<"$runtime_values"
unset IFS

if [[ $cam_ch0 == "true" ]]; then
    cam_ch0=1
else
    cam_ch0=0
fi
if [[ $cam_ch1 == "true" ]]; then
    cam_ch1=1
else
    cam_ch1=0
fi
if [[ $cam_ch2 == "true" ]]; then
    cam_ch2=1
else
    cam_ch2=0
fi
if [[ $cam_ch3 == "true" ]]; then
    cam_ch3=1
else
    cam_ch3=0
fi
cam_ch_bit=$((cam_ch3<<3|cam_ch2<<2|cam_ch1<<1|cam_ch0))

now_ts() { date +%s; }

SYSFS_LINK_I2C2="/sys/bus/i2c/devices/2-0048/link_status"
SYSFS_LINK_I2C1="/sys/bus/i2c/devices/1-0048/link_status"

# 비트마스크를 "ch0 ch1" 형태로 나열한다 (restart_app.sh 의 dc_chs 표기와 동일).
mask_to_chs() {
    local ch out=""
    for ch in 0 1 2 3; do
        [ $(( ($1 >> ch) & 1 )) -eq 1 ] && out="${out}ch${ch} "
    done
    printf '%s' "${out% }"
}

# 시작 마커는 카메라 앱(gstApp) 또는 vcm(PIMCAM 구성)이 쓰고 지우지 않는다. 재부팅 없이 앱이
# 죽으면 마커만 남아 있으므로, 마커가 있고 앱 프로세스도 있을 때만 재생 중으로 본다(#213).
# 앱 이름은 이 프로세스를 띄운 start_cam.sh 의 해석 결과(PIM_CAMERA_APP: gstApp|PIMCAM)를 쓴다.
#
# 프로세스는 한 번 찾은 pid 를 기억해 두고, 그 pid 의 comm 이 여전히 앱 이름인지만 본다(fork 없음).
# pid 가 사라졌거나 다른 프로그램이 그 번호를 쓰면 pgrep 으로 다시 찾는다. 묻는 것은 pgrep -x 와 같다 —
# 그 이름의 프로세스가 있는가. (그 번호가 같은 이름의 스레드로 다시 쓰여도 comm 은 읽힌다. 스레드 이름이
# 앱 이름인 것은 앱 자신의 스레드뿐이라 답은 같다.) pgrep 은 한 번에 CPU 약 90ms 를 써서 매 바퀴 돌리지 않는다(#272).
gstapp_pid=""
gstapp_playing() {
    local app="${PIM_CAMERA_APP:-gstApp}" comm=""
    [ -f "${PIM_CAMERA_SESSION_TIME_FILE:-/tmp/start_video_time_chk}" ] || return 1
    if [ -n "$gstapp_pid" ]; then
        { IFS= read -r comm < "${PIM_CAMERA_PROC_ROOT:-/proc}/$gstapp_pid/comm"; } 2>/dev/null
        [ "$comm" = "$app" ] && return 0
    fi
    gstapp_pid=$(pgrep -x "$app" 2>/dev/null) || { gstapp_pid=""; return 1; }
    gstapp_pid=${gstapp_pid%%$'\n'*}
    [[ $gstapp_pid =~ ^[0-9]+$ ]] || gstapp_pid=""
    return 0
}

# 에러 플래그 파일이 있는 채널을 "ch0 ch1" 형태로 전역 err_chs 에 적는다. 출력으로 넘기면 받는
# 쪽이 명령 치환(서브셸)을 바퀴마다 하나 띄우므로 전역으로 넘긴다 — check_driver_disconnect 와 같다.
err_cam_chs() {
    local ch out=""
    for ch in 0 1 2 3; do
        [ -f "${FLAG_PATH}/err_cam${ch}.log" ] && out="${out}ch${ch} "
    done
    err_chs="${out% }"
}

# 온도가 chk_cpu_temp.sh 가 아무것도 하지 않고 끝낼 값이면 0 을 돌려준다 — 그 스크립트를 바퀴마다
# 띄우지 않으려는 것이다(#286). 스크립트는 정수일 때 1000 으로 나눈 몫이 한계 미만이면 exit 0 하고,
# 그 밖(빈 값·파일 없음·한계 이상)에는 표시와 기록을 남긴다. 여기서는 선행 0 이 없는 9자리 이하
# 정수만 계산한다. 선행 0 값은 bash 산술에서 8진수 오류가 되고, 그 오류는 아래 while 루프를 통째로
# 끊는다(보드 bash 5.0.17 에서 확인). 그런 값과 그 밖의 모든 값은 1 을 돌려 스크립트가 판정하게 한다.
# 스크립트는 파일을 다시 읽으므로, 이제 표시는 여기서 읽은 값과 스크립트가 읽은 값이 연달아 둘 다
# 정상 밖일 때만 남는다. 한 번만 튄 읽기 실패나 값은 표시하지 않고, 이어지면 다음 바퀴에 잡힌다.
cpu_temp_below_max() {
    local v=""
    { IFS= read -r v < "$CPU_TEMP_FILE"; } 2>/dev/null
    [[ $v =~ ^(0|-?[1-9][0-9]{0,8})$ ]] || return 1
    [ $((v / 1000)) -lt "$CPU_TEMP_MAX" ]
}

# check_driver_disconnect() 의 부가 출력. 함수는 리턴값으로 유무만 알려주므로
# 어느 채널인지는 전역으로 넘긴다(command substitution 을 쓰면 서브셸이라 안 된다).
drv_disconnect_mask=0
drv_mask_i2c2=0
drv_mask_i2c1=0

# 마스크로 눕히기 전의 sysfs 원시값. drv_mask_* 는 산술 연산을 위해 -1 을 0 으로
# 바꾸므로 "미확인"과 "정상"의 구분이 사라진다. 그 구분이 필요한 곳에서 쓴다.
drv_raw_i2c2=0
drv_raw_i2c1=0

# disconnect 로그 억제. 루프가 수 초 단위라 매번 찍으면 이 줄이 저널을 메워,
# 채널을 특정해 주는 줄(chk_cam_connect 의 rx3/link)이 뒤로 밀려 사라진다.
# 상태가 바뀌면 즉시 찍고, 같은 상태가 이어지면 이 간격으로만 재확인한다.
DISCONNECT_LOG_REPEAT_SEC=60
drv_log_sig=""
drv_log_ts=0

# 미초기화 스킵 로그 억제. 설정만 켜두고 실제로 스트리밍하지 않는 버스가 있으면
# 이 상태가 무한히 유지되므로 disconnect 와 같은 방식으로 억제한다.
uninit_log_sig=""
uninit_log_ts=0

# sysfs link_status 비트마스크를 읽어서 disconnect된 채널에 에러 플래그 생성
# 비트마스크: bit0=ch0, bit1=ch1, bit2=ch2, bit3=ch3 (cam_ch_bit과 동일)
# sysfs 값: -1=미확인, 0=정상, 1~15=disconnect 비트마스크
# 리턴: 0=disconnect 없음, 1=하나 이상 disconnect
check_driver_disconnect() {
    local mask_i2c2 mask_i2c1 disconnect_mask actual_disconnect

    mask_i2c2=""; mask_i2c1=""
    { IFS= read -r mask_i2c2 < "$SYSFS_LINK_I2C2"; } 2>/dev/null
    { IFS= read -r mask_i2c1 < "$SYSFS_LINK_I2C1"; } 2>/dev/null
    # 눕히기 전에 원시값을 보존한다. 읽기 실패(빈 값)는 0 으로 두어 기존 동작을
    # 유지하고, -1 만 별도 상태로 남긴다.
    drv_raw_i2c2="${mask_i2c2:-0}"
    drv_raw_i2c1="${mask_i2c1:-0}"
    [ -z "$mask_i2c2" ] || [ "$mask_i2c2" -lt 0 ] 2>/dev/null && mask_i2c2=0
    [ -z "$mask_i2c1" ] || [ "$mask_i2c1" -lt 0 ] 2>/dev/null && mask_i2c1=0

    disconnect_mask=$((mask_i2c2 | mask_i2c1))
    actual_disconnect=$((disconnect_mask & cam_ch_bit))

    # 로그에 채널을 찍기 위해 전역으로 올린다. 원시 마스크도 함께 남기는데,
    # 합쳐진 마스크만으로는 어느 버스(des)에서 온 보고인지 알 수 없기 때문이다.
    drv_mask_i2c2=$mask_i2c2
    drv_mask_i2c1=$mask_i2c1
    drv_disconnect_mask=$actual_disconnect

    if [ "$actual_disconnect" -ne 0 ]; then
        for ch in 0 1 2 3; do
            if [ $(( (actual_disconnect >> ch) & 1 )) -eq 1 ]; then
                echo "$(date +'%Y-%m-%d %T,%3N') CAM${ch} DRIVER_DISCONNECT" \
                    > "${FLAG_PATH}/err_cam${ch}.log"
            fi
        done
        return 0
    fi

    return 1
}

# 활성 채널 중, 드라이버가 레지스터 테이블을 이미 실은 버스의 채널만 남긴 마스크.
#
# link_status 는 probe 에서 -1 로 시작해(max9296.c:3894) load_regs 끝에서만 0 이상이
# 된다(max9296.c:1401). 즉 -1 은 "정상"이 아니라 "des 가 아직 프로그램되지 않았다"
# 이고, 이때 읽히는 CTRL3 는 이전 세션이 남긴 잔상이다. 그 값으로 LINK_MODE 를
# 판정하면 멀쩡한 링크를 에러로 올린다(실측: 미초기화 상태의 CTRL3=0xda 를
# mode_unexpected 로 판정해 CAM23_ERR 가 4초마다 반복됐다).
#
# 판정은 버스 단위로 가른다. 한쪽이 미초기화라고 나머지 버스 진단까지 버리면 그쪽
# 카메라 장애가 초기화 창 동안 무음으로 지나간다 — 네 채널을 다 쓰는 구성에서 실제로
# 밟는 경로다. chk_cam_connect.sh 는 부분 마스크를 정상 처리한다(꺼진 쌍은 disable
# 분기로 빠진다).
#
# 쓰지 않는 버스는 STREAMON 이 없어 영영 -1 이지만 애초에 cam_ch_bit 에 없으므로
# 마스크에 영향을 주지 않는다.
#   bit0,1 → i2c2 (ch0/ch1)   bit2,3 → i2c1 (ch2/ch3)
# 결과는 err_cam_chs 와 같은 이유로 출력이 아니라 전역 drv_ready 에 적는다.
drv_ready_mask() {
    local m=$((cam_ch_bit & 0x0f))
    [ "$drv_raw_i2c2" = "-1" ] && m=$((m & ~0x03))
    [ "$drv_raw_i2c1" = "-1" ] && m=$((m & ~0x0c))
    drv_ready=$m
}

if [[ -n "$1" ]]; then
    delay=$1
fi

cam_state_init

function CLEAR_CHK_LOG() {
	local f
	# 없을 때만 만든다. 내용은 MAKE_RESULT_FLAG 가 매 바퀴 다시 쓴다.
	[ -e "$FLAG_PATH/bg_chk_flag.bin" ] || : > "$FLAG_PATH/bg_chk_flag.bin"
	# 지울 표시가 하나라도 있을 때만 rm 을 한 번 띄운다.
	for f in "$FLAG_PATH"/err_* "$FLAG_PATH/wifi_connected.log"; do
		if [ -e "$f" ] || [ -L "$f" ]; then
			rm -f "$FLAG_PATH"/err_* "$FLAG_PATH/wifi_connected.log" 2>/dev/null
			break
		fi
	done
}

function MAKE_RESULT_FLAG() {
	result=0
	if [[ -e ${FLAG_PATH}/err_cam0.log ]]; then 
		result=$(echo "$result + 1" | bc)
		#echo "bg_chk_flag : $result"
	fi
	if [[ -e ${FLAG_PATH}/err_cam1.log ]]; then 
		result=$(echo "$result + 2" | bc)
		#echo "bg_chk_flag : $result"
	fi	
	if [[ -e ${FLAG_PATH}/err_cam2.log ]]; then 
		result=$(echo "$result + 4" | bc)
		#echo "bg_chk_flag : $result"
	fi		
	if [[ -e ${FLAG_PATH}/err_cam3.log ]]; then 
		result=$(echo "$result + 8" | bc)
		#echo "bg_chk_flag : $result"
	fi		
	if [[ -e ${FLAG_PATH}/err_wifi.log ]]; then 
		result=$(echo "$result + 16" | bc)
		#echo "bg_chk_flag : $result"
	fi		
	if [[ -e ${FLAG_PATH}/err_sdcard.log ]]; then 
		result=$(echo "$result + 32" | bc)
		#echo "bg_chk_flag : $result"
	fi		
	if [[ -e ${FLAG_PATH}/err_cpu_temp.log ]]; then 
		result=$(echo "$result + 64" | bc)
		#echo "bg_chk_flag : $result"
	fi		
	if [[ -e ${FLAG_PATH}/err_voltage.log ]]; then 
		result=$(echo "$result + 128" | bc)
		#echo "bg_chk_flag : $result"
	fi
	#echo "$result" >> ${FLAG_PATH}/bg_chk_flag.bin
	
	printf "%d" $result > ${FLAG_PATH}/bg_chk_flag.bin
}

streak_get() {
	local v
	v=$(cat /tmp/cam_state/streak 2>/dev/null | tr -d '\n')
	if [[ ! "$v" =~ ^[0-9]+$ ]]; then
		echo 0
		return 0
	fi
	echo "$v"
}

streak_set() {
	printf "%s" "$1" > /tmp/cam_state/streak 2>/dev/null
}

# channels/chN_error 는 이번 점검 주기의 err_camN.log 유무를 그대로 따른다 — MAKE_RESULT_FLAG 가
# bg_chk_flag 의 카메라 비트를 정하는 기준과 같다. 세우기만 하고 지우지 않던 때에는 링크가
# 복구된 뒤에도 재부팅 전까지 true 로 남았다(지우는 cam_reset_state 는 호출부가 없었다).
# 링크 검사를 건너뛴 주기(gstApp 미재생·드라이버 미초기화)는 err 파일이 없으므로 false 가 된다.
# state·streak 도 그 주기에 healthy·0 으로 돌아가므로 셋이 같은 조건에서 풀린다.
update_cam_state_from_errors() {
	local ch
	for ch in 0 1 2 3; do
		if [ -f "${FLAG_PATH}/err_cam${ch}.log" ]; then
			cam_channel_error "$ch"
		else
			cam_channel_clear "$ch"
		fi
	done
}

CLEAR_CHK_LOG
sleep $delay
logger -p local0.notice "[CHK][$tag:$LINENO] BG check loop start(ch0:$cam_ch0, ch1:$cam_ch1, ch2:$cam_ch2, ch3:$cam_ch3)"

#/opt/pim/bin/chk_cam_disconnect.sh $cam_ch_bit 3 2>/dev/null

while true; do
    sleep 1
    #echo "START!! BG_CHK"
    CLEAR_CHK_LOG
    #wifi check
    #echo "wifi"
    /opt/pim/bin/chk_wifi.sh 2>/dev/null
    #eth0 check
    #echo "eth0"
    "$PIM_CHK_ETH1" "$ping_check_enable" "$test_ip" "$max_cnt" 2>/dev/null
    #sd mount check
    #echo "sd"
    /opt/pim/bin/chk_sd_mount.sh 2>/dev/null
    #cpu temp check
    #echo "temp"
    cpu_temp_below_max || /opt/pim/bin/chk_cpu_temp.sh 2>/dev/null
    #power check
    #echo "volt"
    /opt/pim/bin/chk_voltage.sh 2>/dev/null
    #cam connect check
    #echo "cam"
    if check_driver_disconnect; then
        # 드라이버 마스크는 splitter 에서 한쪽만 빠져도 두 채널을 다 세운다(실측
        # i2c2=3). 여기서 chk_cam_connect 를 건너뛰므로, 채널을 갈라 주는 RX3 를
        # 읽는 경로가 이 분기밖에 없다. 캐시하지 않고 매번 읽는다 — stale 값을
        # 현재처럼 찍으면 drv 와 똑같은 함정이 된다. 보고가 있는 버스만 읽는다.
        # rx3_sig 는 억제 판정용, rx3_info 는 표시용으로 나눈다. hint 에는 경과
        # 시간이 들어가 매초 달라지므로, 서명에 섞으면 억제가 통째로 무력화된다.
        rx3_info=""; rx3_sig=""
        if [ "$drv_mask_i2c2" -ne 0 ]; then
            rx3_r=$(read_rx3_links 2)
            rx3_sig="$rx3_sig|$rx3_r"
            rx3_info="$rx3_info rx3_2=$rx3_r$(rx3_link_hint 2 "$rx3_r")"
        fi
        if [ "$drv_mask_i2c1" -ne 0 ]; then
            rx3_r=$(read_rx3_links 1)
            rx3_sig="$rx3_sig|$rx3_r"
            rx3_info="$rx3_info rx3_1=$rx3_r$(rx3_link_hint 1 "$rx3_r")"
        fi
        drv_log_now=$(now_ts)
        drv_log_cur="$drv_disconnect_mask|$drv_mask_i2c2|$drv_mask_i2c1|$rx3_sig"
        if [ "$drv_log_cur" != "$drv_log_sig" ] ||
           [ $((drv_log_now - drv_log_ts)) -ge "$DISCONNECT_LOG_REPEAT_SEC" ]; then
            logger -p local0.notice "[CHK][$tag:$LINENO] driver detected disconnect($(mask_to_chs "$drv_disconnect_mask")), skip chk_cam_connect (i2c2=$drv_mask_i2c2 i2c1=$drv_mask_i2c1$rx3_info)"
            drv_log_sig="$drv_log_cur"
            drv_log_ts=$drv_log_now
        fi
    elif ! gstapp_playing; then
        drv_log_sig=""
        if [ -f "${PIM_CAMERA_SESSION_TIME_FILE:-/tmp/start_video_time_chk}" ]; then
            logger -p local0.info "[CHK][$tag:$LINENO] skip chk_cam_connect: gstApp not running"
        else
            logger -p local0.info "[CHK][$tag:$LINENO] skip chk_cam_connect: gstApp not yet playing"
        fi
    else
        # disconnect 가 풀렸다. 다음에 다시 빠지면 같은 값이라도 즉시 찍히도록
        # 억제 상태를 비운다. 안 그러면 짧게 붙었다 떨어질 때 로그가 통째로 빠진다.
        drv_log_sig=""
        # 미초기화 버스는 빼고 준비된 버스만 검사한다(drv_ready_mask 주석 참조).
        drv_ready_mask
        if [ "$drv_ready" -ne "$cam_ch_bit" ]; then
            if [ "$drv_ready" -eq 0 ]; then
                uninit_act="skip chk_cam_connect"
            else
                uninit_act="chk_cam_connect on [$(mask_to_chs "$drv_ready")]"
            fi
            uninit_now=$(now_ts)
            uninit_cur="$drv_raw_i2c2|$drv_raw_i2c1|$cam_ch_bit"
            if [ "$uninit_cur" != "$uninit_log_sig" ] ||
               [ $((uninit_now - uninit_log_ts)) -ge "$DISCONNECT_LOG_REPEAT_SEC" ]; then
                logger -p local0.notice "[CHK][$tag:$LINENO] driver not initialized (i2c2=$drv_raw_i2c2 i2c1=$drv_raw_i2c1 en=$(mask_to_chs "$cam_ch_bit")): $uninit_act"
                uninit_log_sig="$uninit_cur"
                uninit_log_ts=$uninit_now
            fi
        else
            # 전 버스가 초기화됐다. 다시 미초기화로 돌아가면 같은 값이라도 즉시
            # 찍히도록 억제 상태를 비운다 — drv_log_sig 와 같은 이유다.
            uninit_log_sig=""
        fi
        if [ "$drv_ready" -ne 0 ]; then
            /opt/pim/bin/chk_cam_connect.sh $drv_ready 2>/dev/null
        fi
    fi

    update_cam_state_from_errors
    #make result cmd
    #echo "make flag"
    MAKE_RESULT_FLAG
    #echo "led"
    /opt/pim/bin/led_ctrl.sh 2>/dev/null

    if [ -f /tmp/init_cam_flag ] || [ -f /tmp/restart_flag ]; then
        i=0
		streak_set 0
		cam_reset_streak
        continue
    fi

	err_cam_chs
	if [ -n "$err_chs" ]; then
		# streak 증가는 cam_inc_streak(cam_state.sh)이 단독으로 수행한다.
		# 같은 /tmp/cam_state/streak 파일을 streak_set으로 또 쓰면 2씩 증가한다.
		cam_inc_streak
		streak=$(streak_get)
		# streak 은 연속 실패 '횟수'다. 채널 번호로 오해하기 쉬워 채널을 함께 찍는다.
		logger -p local0.crit "[CHK][$tag:$LINENO] cam disconnect : streak=$streak ($err_chs)"
	else
		streak_set 0
		cam_reset_streak
	fi

done
