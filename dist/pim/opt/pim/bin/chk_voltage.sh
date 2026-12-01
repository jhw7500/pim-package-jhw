#!/bin/bash
FLAG_PATH="/tmp"
tag=${0##*/}
_now=$EPOCHREALTIME
printf -v timestamp '%(%Y-%m-%d %T)T' "${_now%[.,]*}"
_us=${_now##*[.,]}
timestamp="$timestamp,${_us:0:3}"
volt_min=20.4
volt_max=27.6
MCP_TRUST_TOOL="/opt/pim/bin/mcp_trust_test"

# 도구 출력에서 "voltage" 가 든 줄마다 ':' 둘째 필드를 공백 없이 꺼낸다. 예전의 grep | cut | tr 과 같은 값이
# 되도록 줄마다 줄바꿈으로 잇고(빈 필드도 한 줄이다) 끝의 줄바꿈만 뗀다.
volt_out=$("$MCP_TRUST_TOOL")
volt_data=""
volt_lines=0
while IFS= read -r volt_line; do
	[[ $volt_line == *voltage* ]] || continue
	[[ $volt_line == *:* ]] && volt_line=${volt_line#*:}
	volt_line=${volt_line%%:*}
	[ "$volt_lines" -gt 0 ] && volt_data+=$'\n'
	volt_data+=${volt_line// /}
	volt_lines=$((volt_lines + 1))
done <<< "$volt_out"
while [[ $volt_data == *$'\n' ]]; do volt_data=${volt_data%$'\n'}; done

# 소수 4자리까지의 양수(예: 22.8211, 20.4)를 1/10000 단위 정수로 바꿔 $2 에 둔다. 그 형태가 아니면 실패한다.
to_fixed4() {
	[[ $1 =~ ^([0-9]{1,9})(\.([0-9]{1,4}))?$ ]] || return 1
	local frac="${BASH_REMATCH[3]}0000"
	printf -v "$2" '%d' "$((10#${BASH_REMATCH[1]}${frac:0:4}))"
}

# 도구는 전압을 소수 4자리로 낸다. 문턱값과 전압이 모두 위 형태면 정수로 비교하고, 아니면 예전처럼 bc 에 맡긴다.
is_under_max=""
if to_fixed4 "$volt_min" volt_min_fixed && to_fixed4 "$volt_max" volt_max_fixed && to_fixed4 "$volt_data" volt_fixed; then
	is_over_min=0; [ "$volt_min_fixed" -lt "$volt_fixed" ] && is_over_min=1
	is_under_max=0; [ "$volt_max_fixed" -gt "$volt_fixed" ] && is_under_max=1
else
	is_over_min=$(echo "$volt_min < $volt_data" | bc)
	[ "$is_over_min" -eq 1 ] && is_under_max=$(echo "$volt_max > $volt_data" | bc)
fi
if [ "$is_over_min" -eq 1 ]; then
	if [ "$is_under_max" -eq 1 ] ; then
        	exit 0
	else
		logger -p local0.error "[CHK][${tag}:${LINENO}] Voltage High error : ${volt_data}"
		echo "${timestamp} VOLTAGE ERR" >> "${FLAG_PATH}/err_voltage.log"
        exit 1
	fi
else
logger -p local0.error "[CHK][${tag}:${LINENO}] Voltage Low error : ${volt_data}"
echo "${timestamp} VOLTAGE ERR" >> "${FLAG_PATH}/err_voltage.log"
	exit 1
fi
