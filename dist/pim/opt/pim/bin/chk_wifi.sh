#!/bin/bash
FLAG_PATH="/tmp"
tag=${0##*/}
_now=$EPOCHREALTIME
printf -v timestamp '%(%Y-%m-%d %T)T' "${_now%[.,]*}"
_us=${_now##*[.,]}
timestamp="$timestamp,${_us:0:3}"

write_wifi_err() {
    local msg="$1"
    printf "%s %s\n" "$timestamp" "$msg" > "${FLAG_PATH}/err_wifi.log"
}

write_wifi_connected() {
    local msg="$1"
    printf "%s %s\n" "$timestamp" "$msg" > "${FLAG_PATH}/wifi_connected.log"
}

JSON_PREFIX=edgeconf_
JSON_SUFFIX=.json
# lspci 가 이름에 "Marvell Technology" 를 붙이는 제조사 ID(0x11ab·0x1b4b)의 장치를 PCI 버스에서 sysfs 로 찾는다.
# lspci 는 한 번에 CPU 약 45ms 를 써서 매 바퀴 돌리지 않는다(#272). 결과는 예전의 lspci | grep -o 처럼
# 장치마다 한 줄씩 PCI_FIND 에 둔다 — 장치가 하나일 때만 아래의 비교를 통과한다.
PCI_DEVICES_DIR="/sys/bus/pci/devices"
pci_find_marvell() {
    local f v
    PCI_FIND=""
    for f in "$PCI_DEVICES_DIR"/*/vendor; do
        [ -r "$f" ] || continue
        v=""
        { IFS= read -r v < "$f"; } 2>/dev/null
        case "$v" in
            0x11ab|0x1b4b) PCI_FIND="${PCI_FIND:+$PCI_FIND$'\n'}Marvell Technology" ;;
        esac
    done
    [ -n "$PCI_FIND" ]
}

TEST_CONFIG_FILE=""
for f in /root/shared_v/${JSON_PREFIX}*${JSON_SUFFIX}; do
    [ -e "$f" ] || continue
    if [ -z "$TEST_CONFIG_FILE" ] || [ "$f" -nt "$TEST_CONFIG_FILE" ]; then
        TEST_CONFIG_FILE="$f"
    fi
done
pci_find_marvell


for ((i=1;i<3;i++)); do
	if [ "$PCI_FIND" != "Marvell Technology" ]; then
		sleep 0.5
		pci_find_marvell
	else 
		break;
	fi	
done
	
if [ $i == 3 ] ; then
	write_wifi_err "WIFI ERR"
	logger -p local0.error "[CHK][$tag:$LINENO] WIFI PCI ERR"
else	
	IW_DEV_RESULT=$(iw dev 2> /dev/null)
	# 예전의 echo | grep -o 처럼 나온 횟수만큼 줄을 만든다 — 한 번 나올 때만 아래의 비교를 통과한다.
	WLAN0_FIND=""
	_iw_rest=$IW_DEV_RESULT
	while [[ $_iw_rest == *wlp1s0* ]]; do
		WLAN0_FIND="${WLAN0_FIND:+$WLAN0_FIND$'\n'}wlp1s0"
		_iw_rest=${_iw_rest#*wlp1s0}
	done
		
	if [ "$WLAN0_FIND" != "wlp1s0" ]; then
		logger -p local0.error "[CHK][$tag:$LINENO] WIFI IW ERR"
		write_wifi_err "WIFI ERR"
	else
		WIFI_IP=$(ifconfig wlp1s0 | awk '/inet / {print $2}')
		if [ "$WIFI_IP" ] ; then
			logger -p local0.debug "[CHK][$tag:$LINENO] WIFI IP ADDR : $WIFI_IP"
			write_wifi_connected "$WIFI_IP"
		fi
			
		
		val=$(cat "$TEST_CONFIG_FILE" | grep wifi_signal_check | cut -d':' -f2 | cut -d',' -f1 | tr -d '"' | tr -d '\r\n')
		if [ "$val" == "y" ]; then
			WIFI_SSID=$(iw wlp1s0 link | grep SSID | cut -d':' -f2)
			if [ -z "$WIFI_SSID" ] ; then
				logger -p local0.error "[CHK][$tag:$LINENO] WIFI CONNECT ERR"
				write_wifi_err "${WIFI_IP}"
			else
				_success_value=" 0% packet loss"
				IP_ADDR=$(cat "$TEST_CONFIG_FILE" | grep wifi_test_ip_addr | cut -d':' -f2 | cut -d',' -f1 | tr -d '"' | tr -d '\r\n')
				WIFI_SIG=$(iw wlp1s0 link | grep signal | cut -d':' -f2 | tr -d ' ' | tr -d 'dBm')
				logger -p local0.debug "[CHK][$tag:$LINENO] WIFI SSID : $WIFI_SSID"
				logger -p local0.debug "[CHK][$tag:$LINENO] WIFI Signal : $WIFI_SIG dBm"	
				logger -p local0.debug "[CHK][$tag:$LINENO] SERVER IP ADDR : $IP_ADDR"
				WIFI_PING=$(ping $IP_ADDR -c 3 -W 3 -s 1000)	
				if [[ $WIFI_PING != *"$_success_value"* ]]; then
					logger -p local0.info "[CHK][$tag:$LINENO] WIFI PING ERR"
					write_wifi_err "WIFI ERR"
				fi
			fi
		fi		
	fi
fi	
