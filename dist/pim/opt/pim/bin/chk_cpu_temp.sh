#!/bin/bash

FLAG_PATH="/tmp"
tag=${0##*/}

THERMAL_TEMP_FILE="/sys/devices/virtual/thermal/thermal_zone0/temp"
CPU_TMP_VAL=""
{ IFS= read -r CPU_TMP_VAL < "$THERMAL_TEMP_FILE"; } 2>/dev/null
MAX_CPU_TEMP=85
# 커널은 온도를 정수 한 줄로 낸다. 그 형태일 때만 나누고, 못 읽었거나 정수가 아니면 CPU_TEMP 를 비워
# 아래 오류 쪽으로 간다.
CPU_TEMP=""
if [[ $CPU_TMP_VAL =~ ^-?[0-9]+$ ]]; then
	CPU_TEMP=$((CPU_TMP_VAL / 1000))
fi
if [ -n "$CPU_TEMP" ] && [ "$CPU_TEMP" -lt "$MAX_CPU_TEMP" ]
then
	exit 0
else
	_now=$EPOCHREALTIME
	printf -v timestamp '%(%Y-%m-%d %T)T' "${_now%[.,]*}"
	_us=${_now##*[.,]}
	timestamp="$timestamp,${_us:0:3}"
	echo "${timestamp} CPU TEMP ERR" >> ${FLAG_PATH}/err_cpu_temp.log
    temp=$(cat /tmp/temp)
    if [ $CPU_TEMP -gt 90 ]; then
        if [ "$temp" != "$CPU_TEMP" ]; then
            logger -p local0.err [CHK][$tag:$LINENO] CPU TEMP ERR : $CPU_TEMP
        fi
    else
        if [ "$temp" != "$CPU_TEMP" ]; then
            logger -p local0.warn [CHK][$tag:$LINENO] CPU TEMP : $CPU_TEMP
        fi
    fi
    echo $CPU_TEMP > /tmp/temp
	exit 1
fi

