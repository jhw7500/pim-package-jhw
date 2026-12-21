#!/bin/bash
tag=$(basename "$0")
KEY=DSK

logger -p local0.info "[$KEY][$tag:$LINENO] start"
#LOGFILE="disk_io_monitor.log"
INTERVAL=3

while true; do
    #iostat_output=$(iostat -x 1 2 | awk '$1 ~ /^[a-zA-Z0-9]/ && $NF ~ /^[0-9.]+$/ {print $1, $NF}')
    #iostat_output=$(iostat -x 1 2 | awk '/^Device:/ {getline} {if ($1 != "" && $NF != "") print $1, $NF}')
    #iostat_ouput=$(iostat -x 1 2 | awk '$1 ~ /^mmcblk/ {print $1, $NF}')
    # 앞 7줄 뒤의 mmcblk 줄 가운데 사용률(마지막 칸)이 숫자이고 100 이상인 줄만 awk 한 번으로 고른다.
    # 예전의 awk 두 개 + 장치마다 bc 와 같은 판정이다. 고른 줄이 없으면 반복은 한 번도 돌지 않는다.
    iostat -x 1 2 | awk 'NR > 7 && $1 ~ /^mmcblk/ && $NF ~ /^[0-9]+([.][0-9]+)?$/ && $NF + 0 >= 100 { print $1, $NF }' |
    while read -r device util; do
        #echo "$(date) - Disk I/O utilization for $device is $util%."
        logger -p local0.warn "[$KEY][$tag:$LINENO] Disk I/O utilization for $device is $util%"
    done
    sleep $INTERVAL
done

logger -p local0.notice "[$KEY][$tag:$LINENO] exit"
