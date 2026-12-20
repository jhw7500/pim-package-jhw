#!/bin/bash

### BEGIN INIT INFO
# Provides: cis
# Required-Start: $network
# Required-Stop: $network
# Default-Start: 2 3 4 5
# Default-Stop: 0 1 6
# Short-Description: 
### END INIT INFO

# 수동 업그레이드 장비는 부팅 때 WLAN 이 없으면 연속 3회까지만 재부팅한다.
_wlan_reboot_file=/var/lib/pim-cis/wlan_reboots
_wlan_reboot_max=3

# 다음 횟수를 저장하고 다시 읽어 맞을 때만 재부팅을 허락한다. 상한, 손상된 값, 저장 실패는 거부한다.
wlan_reboot_allowed() {
    local count next
    if [[ -e $_wlan_reboot_file ]]; then
        count=$(cat "$_wlan_reboot_file" 2>/dev/null) || return 1
    else
        count=0
    fi
    [[ $count =~ ^[0-9]{1,3}$ ]] || return 1
    (( 10#$count < _wlan_reboot_max )) || return 1
    next=$(( 10#$count + 1 ))
    mkdir -p "${_wlan_reboot_file%/*}" 2>/dev/null || return 1
    echo "$next" > "$_wlan_reboot_file.tmp" 2>/dev/null || return 1
    mv -f "$_wlan_reboot_file.tmp" "$_wlan_reboot_file" 2>/dev/null || return 1
    sync
    [[ $(cat "$_wlan_reboot_file" 2>/dev/null) == "$next" ]]
}

start() {
    _dev_wlan=$(python3 /opt/cis/bin/getconfval.py dev_wlan | tr -d '\r\n')
    _daughterboard_type=$(python3 /opt/cis/bin/getconfval.py daughterboard_type | tr -d '\r\n')

    #rm /etc/netplan/${_dev_wlan}.yaml > /dev/null 2>&1
    /opt/cis/bin/automnt.sh start
    /opt/cis/bin/init_daughter_gpio.sh
    for var in {1..120}; do
        WLAN0_FIND=$(iw dev | \grep -o "${_dev_wlan}")
        if [ "${WLAN0_FIND}" = "${_dev_wlan}" ]; then
            break;
        fi
        sleep 0.5
    done
    WLAN0_FIND=$(iw dev | \grep -o "${_dev_wlan}")
    
    if [ -n "${WLAN0_FIND}" ] && [ "${WLAN0_FIND}" = "${_dev_wlan}" ]; then
        rm -f "$_wlan_reboot_file"
        mkdir /var/run/sea
        python3 /opt/cis/bin/db_fw_check.py > /dev/null 2> /dev/null
        if [[ ! -e /opt/pim/etc/manual-upgrade.sha256 ]]; then
            python3 /opt/cis/bin/auto_fwupgrade.py > /dev/null 2> /dev/null
            python3 /opt/cis/bin/init.py power_on > /dev/null 2> /dev/null
            python3 /opt/cis/bin/update_network.py --force > /dev/null 2> /dev/null
        fi
        
        cism start
        wifim start
        if [ "${_daughterboard_type}" != "none" ]; then
            adab start > /dev/null 2> /dev/null
            dbmon start
        fi
        
        disco_react start

        longrun service_start
    elif [[ -e /opt/pim/etc/manual-upgrade.sha256 ]]; then
        if wlan_reboot_allowed; then
            echo "WLAN unavailable: reboot $(cat "$_wlan_reboot_file") of $_wlan_reboot_max" >&2
            reboot
        else
            echo "WLAN unavailable: reboot limit reached or count not saved ($_wlan_reboot_file)" >&2
            return 1
        fi
    else
        reboot
    fi
}

stop() {
    fwdriver stop
    disco_react stop
    cism stop
    dbmon stop
    wifim stop
    longrun stop
    /opt/cis/bin/automnt.sh stop
}

case $1 in
        start|stop) $1;;
        restart) stop; start;;
        *) echo "Run as $0"; exit 1;;
esac