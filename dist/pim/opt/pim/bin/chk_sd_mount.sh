#!/bin/bash
FLAG_PATH="/tmp"
SUCCESS_VAL="/dev/mmcblk1p1"
_now=$EPOCHREALTIME
printf -v timestamp '%(%Y-%m-%d %T)T' "${_now%[.,]*}"
_us=${_now##*[.,]}
timestamp="$timestamp,${_us:0:3}"
tag=${0##*/}
folder=/mnt/sd_cam/test
file=sd_write_test
PROC_MOUNTS=/proc/mounts

if [ ! -d  $folder ]; then
    logger -p local0.notice "[CHK][$tag:$LINENO] mkdir $folder"
    mkdir $folder
fi

CHECK_MOUNT_WELL() {
    # SD 장치가 마운트되어 있는가 — df 를 띄우지 않고 마운트 표에서 첫 칸이 그 장치인 줄을 찾는다
    # (#286). df 와 달리 statfs 를 부르지 않으므로, 마운트는 남았는데 statfs 가 실패하는 카드는
    # 여기를 지나 아래 쓰기 시험에서 걸린다(그때는 "SD MOUNT ERR" 줄 없이 오류 표시만 남는다).
    local src rest mounted=0
    { while read -r src rest; do
        if [ "$src" = "$SUCCESS_VAL" ]; then
            mounted=1
            break
        fi
    done < "$PROC_MOUNTS"; } 2>/dev/null
    if [ "$mounted" -eq 1 ] ; then
	if [ ! -d "$folder" ]; then
		mkdir $folder
		if [ $? -ne 0 ]; then
			logger -p local0.error "[CHK][$tag:$LINENO] sd mkdir $folder error"
			echo "${timestamp} SDCARD MNT ERR" >> ${FLAG_PATH}/err_sdcard.log
			exit 1
		fi
	fi
	
	{ : >> $folder/$file; } > /dev/null 2>&1
	if [ $? -eq 0 ]; then
		#echo "touch ok"
		rm $folder/$file > /dev/null 2>&1
		if [ $? -eq 0 ]; then
			#echo "rm ok"
			#logger -p local0.debug "[CHK][$tag:$LINENO] sd mount & write ok"
			exit 0
		else
			#echo "rm error"
			echo "${timestamp} SDCARD MNT ERR" >> ${FLAG_PATH}/err_sdcard.log
			exit 1
		fi
	else
		echo "${timestamp} SDCARD MNT ERR" >> ${FLAG_PATH}/err_sdcard.log
		exit 1
	fi
    else
        logger -p local0.info [CHK][$tag:$LINENO] SD MOUNT ERR
	    echo "${timestamp} SDCARD MNT ERR" >> ${FLAG_PATH}/err_sdcard.log
        exit 1
    fi
}

CHECK_MOUNT_WELL
