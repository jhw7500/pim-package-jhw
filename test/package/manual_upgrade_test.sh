#!/usr/bin/env bash
# 실제 ARM64 dpkg와 임시 루트에서만 실행한다. 서비스와 의존성은 대역이다.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
deb=${1:-"$root/release/pim-mp-1.0.0.15-manual.deb"}
test -f "$deb"
extra=()
# 후보 --rollback 기존DEB 복구DEB [installed|unpacked|half-configured]
# 후보 --from 설치된DEB
if [[ ${2:-} == --rollback ]]; then
    [[ $# == 4 || $# == 5 ]]
    test -f "$3" && test -f "$4"
    extra=(-v "$(realpath "$3"):/input/original.deb:ro" -v "$(realpath "$4"):/input/recovery.deb:ro"
           -e "ROLLBACK_STATE=${5:-installed}")
elif [[ ${2:-} == --from ]]; then
    [[ $# == 3 ]]
    test -f "$3"
    extra=(-v "$(realpath "$3"):/input/original.deb:ro")
elif [[ $# == 3 ]]; then
    test -f "$2" && test -f "$3"
    extra=(-v "$(realpath "$2"):/input/wdt3.deb:ro" -v "$(realpath "$3"):/input/wdt4.deb:ro")
elif (( $# > 1 )); then
    exit 2
fi
docker run -i --rm --read-only --network none --platform linux/arm64 \
    --tmpfs /trial:exec,size=768m --tmpfs /tmp --tmpfs /var/log --pids-limit=96 \
    --security-opt=no-new-privileges --cap-drop=ALL --cap-add=SYS_CHROOT \
    --cap-add=CHOWN --cap-add=DAC_OVERRIDE --cap-add=FOWNER \
    -v "$(realpath "$deb"):/input/update.deb:ro" "${extra[@]}" \
    -v "$root/dist/pim/DEBIAN:/input/legacy:ro" \
    pim-builder-ubuntu20.04-arm64 /bin/bash -seu <<'PROBE'
set -o pipefail
test -f /.dockerenv
test "$(stat -f -c %T /trial)" = tmpfs
test "$(dpkg --print-architecture)" = arm64
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
cd /trial
r=/trial/board
mkdir -p "$r"/{bin,dev,lib/aarch64-linux-gnu,usr/share/debconf,var/lib/dpkg/{info,triggers,updates},var/log,run,tmp,etc}
touch "$r/var/lib/dpkg/status" "$r/dev/null"
cp -L /bin/{bash,basename,sha256sum} "$r/bin/"
cp -L /lib/ld-linux-aarch64.so.1 "$r/lib/"
cp -L /lib/aarch64-linux-gnu/{libc.so.6,libdl.so.2,libtinfo.so.6} "$r/lib/aarch64-linux-gnu/"
cp -L /lib/aarch64-linux-gnu/{libpthread.so.0,libyaml-0.so.2,libjsoncpp.so.1,libstdc++.so.6,libgcc_s.so.1,libm.so.6} "$r/lib/aarch64-linux-gnu/"
mkdir -p "$r/usr/lib/locale" "$r/var/run"
cp -a /usr/lib/locale/C.UTF-8 "$r/usr/lib/locale/"
ln -s bash "$r/bin/sh"
# cis 모델의 postinst는 change_line.sh로 LED 줄을 바꾸므로 실제 grep과 sed가 필요하다.
cp -L /bin/{grep,sed} "$r/bin/"
ldd /bin/{grep,sed} | while read -r _ arrow lib _; do
    if [[ $arrow == '=>' && $lib == /* ]]; then cp -L "$lib" "$r/lib/aarch64-linux-gnu/"; fi
done
# debconf의 모델은 아래 set_model cis-a2와 같다. 실제 장비도 일반 설치기가 두 값을 같게 만든다.
echo 'db_get() { RET=cis-a2; }' > "$r/usr/share/debconf/confmodule"
cat > "$r/bin/systemctl" <<'END'
#!/bin/bash
set -eu
echo "$*" >> /run/actions
case "$1" in
stop)
    if [[ "$2" == "${BLOCK:-}" ]]; then exit 23; fi
    if [[ "$2" == sd-mount.service && "${BLOCK:-}" == restart ]]; then
        echo active > /run/cam-operate.service
    fi
    if [[ $2 == pim-gate.service && ${BLOCK:-} == failed ]]; then exit 0; fi
    echo inactive > "/run/$2"
    ;;
show)
    if [[ $5 == pim-gate.service && ${BLOCK:-} == gate-query ]]; then exit 23; fi
    case "$3" in
    ActiveState) read -r state < "/run/$5"; echo "$state" ;;
    Result) echo success ;;
    *) exit 61 ;;
    esac ;;
*) exit 62 ;;
esac
END
cat > "$r/bin/pgrep" <<'END'
#!/bin/bash
[[ "${BLOCK:-}" != unknown ]] || exit 2
[[ "$1" == -x && "$2" == "${BLOCK:-}" ]]
END
for f in logger sync depmod; do
    cat > "$r/bin/$f" <<'END'
#!/bin/bash
echo "$0" >> /run/actions
END
done
chmod 755 "$r/bin/"{systemctl,pgrep,logger,sync,depmod}
begin_case() {
    echo "case=$1"
    export BLOCK=${2:-}
    echo active > "$r/run/cam-operate.service"
    echo active > "$r/run/sd-mount.service"
    echo active > "$r/run/pim-gate.service"
    : > "$r/run/actions"
}
install_trial() {
    dpkg --root="$r" --log="$r/var/log/dpkg.log" --force-confold -i "$1" </dev/null
}
check_version() {
    local got
    got=$(dpkg-query --admindir="$r/var/lib/dpkg" -W -f='${Version} ${Status}' pim-mp)
    echo "current=$got"
    test "$got" = "$1 install ok installed"
    test -z "$(dpkg --root="$r" --audit)"
}
mkdir -p base/DEBIAN deps/DEBIAN
cat > base/DEBIAN/control <<'END'
Package: pim-mp
Version: 1.0.0.14
Architecture: arm64
Maintainer: Test <test@example.invalid>
Description: initial package fixture
END
cat > deps/DEBIAN/control <<'END'
Package: trial-dependencies
Version: 1
Architecture: arm64
Maintainer: Test <test@example.invalid>
Provides: python3, python3-yaml, jq, util-linux, procps
Description: simulated dependency metadata only
END
# .14의 네 파일은 conffiles가 아닌 일반 패키지 파일이다.
mkdir -p base/etc/{cts,netplan}
touch base/etc/{defaultconf.json,cts/model_override.json,resolv.conf,netplan/interfaces}
cp /input/legacy/{prerm,postrm} base/DEBIAN/
dpkg-deb -b deps deps.deb
if [[ -f /input/original.deb ]]; then
    # 기존 설치 상태를 재현한다. 신규 설치용 초기화는 실행하지 않는다.
    dpkg-deb -R /input/original.deb original
    mv original/DEBIAN/{preinst,postinst} /trial/
    dpkg-deb -Znone -b original base.deb
else
    dpkg-deb -b base base.deb
fi
install_trial /trial/deps.deb
subject=/input/update.deb
reject() {
    if dpkg --root="$r" "$@" -i "$subject" </dev/null >failure.log 2>&1; then
        echo "unexpected upgrade success" >&2
        exit 1
    fi
    grep -q 'pre-installation script subprocess returned error' failure.log || { cat failure.log; exit 1; }
}
begin_case fresh
reject --force-confold
test ! -s "$r/run/actions"
install_trial /trial/base.deb
version=1.0.0.14
if [[ -f /input/original.deb ]]; then
    version=$(dpkg-deb -f /input/original.deb Version)
    check_version "$version"
    for script in preinst postinst; do
        cp "/trial/$script" "$r/var/lib/dpkg/info/pim-mp.$script"
    done
elif [[ -f /input/wdt4.deb ]]; then
    for stage in wdt3 wdt4; do
        begin_case "$stage"
        install_trial "/input/$stage.deb"
        version=1.0.0.14+$stage
        check_version "$version"
    done
fi
mkdir -p "$r"/{etc/ssh,etc/netplan,root/.ssh,root/shared_v}
settings=(
    etc/defaultconf.json etc/cts/model_override.json etc/ssh/sshd_config
    etc/ssh/ssh_host_ed25519_key root/.ssh/authorized_keys
    etc/passwd etc/shadow etc/group etc/gshadow etc/hostname etc/hosts
    etc/netplan/01-board.yaml etc/watchdog.conf root/shared_v/edgeconf_pim.json
    root/shared_v/ord_vcm_conf.json etc/resolv.conf etc/netplan/interfaces
)
for f in "${settings[@]}"; do
    printf 'trial-only-%s\n' "$f" > "$r/$f"
    chmod 600 "$r/$f"
done
chmod 644 "$r/etc/defaultconf.json"
chmod 755 "$r/etc/cts/model_override.json"
# 장비의 모델 파일은 일반 설치기가 init_model.sh로 만들며 패키지에는 없다.
dpkg-deb --fsys-tarfile /input/update.deb | tar -xO ./opt/cis/bin/init_model.sh > init_model.sh
set_model() {
    chroot "$r" /bin/bash -s -- "$1" < init_model.sh
}
set_model cis-a2
settings+=(etc/cts/model_info.json)

snapshot() {
    (cd "$r"; sha256sum "${settings[@]}"; stat -c '%n %a %u %g' "${settings[@]}")
}
snapshot > before
intact() {
    snapshot > after
    cmp before after
    echo "settings OK count=${#settings[@]}"
}
expected=$(dpkg-deb -f "$subject" Version)
if [[ -f /input/recovery.deb ]]; then
    subject=/input/recovery.deb
    begin_case wrong-origin
    reject --force-confold
    test ! -s "$r/run/actions"
    check_version "$version"
    intact
    begin_case "$version-to-$ROLLBACK_STATE"
    case "$ROLLBACK_STATE" in
        installed)
            install_trial /input/update.deb
            check_version "$expected"
            ;;
        unpacked|half-configured)
            dpkg --root="$r" --force-confold --unpack /input/update.deb </dev/null
            if [[ $ROLLBACK_STATE == half-configured ]]; then
                printf 'fault injection\n' > "$r/usr/local/bin/vsd"
                if dpkg --root="$r" --force-confold --configure pim-mp </dev/null >config.log 2>&1; then
                    exit 1
                fi
                grep -x 'usr/local/bin/vsd: FAILED' config.log
            fi
            state=$(dpkg-query --admindir="$r/var/lib/dpkg" -W -f='${Version} ${Status}' pim-mp)
            echo "$state"
            test "$state" = "$expected install ok $ROLLBACK_STATE"
            ;;
        *) exit 2 ;;
    esac
    intact
    version=$expected
    expected=$(dpkg-deb -f "$subject" Version)
fi
if [[ ${ROLLBACK_STATE:-installed} == installed ]]; then
    begin_case missing-confold
    reject
    test ! -s "$r/run/actions"
    reject --force-confold --force-confnew
    test ! -s "$r/run/actions"
    mkdir -p "$r/root/fwupgrade/.incomplete"
    reject --force-confold
    test ! -s "$r/run/actions"
    rmdir "$r/root/fwupgrade/.incomplete"
    intact
    if [[ ! -f /input/recovery.deb && $expected != *~rc1 ]]; then
        for block in failed gate-query; do
            begin_case "preflight-$block" "$block"
            if [[ $block == failed ]]; then echo failed > "$r/run/pim-gate.service"; fi
            reject --force-confold
            grep -qx 'show -p ActiveState --value pim-gate.service' "$r/run/actions"
            if grep -q '^stop ' "$r/run/actions"; then cat "$r/run/actions"; exit 1; fi
            if [[ $block == failed ]]; then
                grep -Fq 'ActiveState=failed' failure.log
            else
                grep -Fq 'Cannot read pim-gate.service state' failure.log
            fi
            check_version "$version"
            intact
        done
        begin_case preflight-inactive
        echo inactive > "$r/run/pim-gate.service"
        dpkg-deb -e "$subject" candidate-control
        DPKG_FORCE=confold chroot "$r" /bin/bash -s -- upgrade "$version" < candidate-control/preinst
        grep -qx 'stop sd-mount.service' "$r/run/actions"
        if grep -qx 'stop pim-gate.service' "$r/run/actions"; then exit 1; fi
        for model in none missing; do
            begin_case "model-$model"
            rm "$r/etc/cts/model_info.json"
            if [[ $model == none ]]; then echo '{"model_name":"none"}' > "$r/etc/cts/model_info.json"; fi
            reject --force-confold
            grep -Fq "Unknown model in /etc/cts/model_info.json: $model" failure.log
            test ! -s "$r/run/actions"
            check_version "$version"
            if [[ -f /input/original.deb && $version == 1.0.0.14 ]]; then
                # 1.0.0.14의 postinst는 되감기(abort-upgrade)에서 debconf의 모델로 이 파일을 다시 쓴다.
                grep -q '"model_name":"cis-a2"' "$r/etc/cts/model_info.json"
                echo "PASS model file rewritten by the 1.0.0.14 rollback"
            elif [[ $model == none ]]; then
                grep -qx '{"model_name":"none"}' "$r/etc/cts/model_info.json"
            else
                test ! -e "$r/etc/cts/model_info.json"
            fi
            set_model cis-a2
            intact
        done
    fi
    for block in cam-operate.service gstApp PIMCAM unknown sd-mount.service restart pim-gate.service; do
        begin_case "blocked-$block" "$block"
        reject --force-confold
        grep -qx 'stop cam-operate.service' "$r/run/actions"
        check_version "$version"
        intact
    done
    if [[ $expected == *wdt4.rollback.rc1 ]]; then
        begin_case pending-auto-update
        echo 'PIM_DEB_FILE     : pim-mp-1.0.0.14+wdt4.deb' > "$r/root/fwupgrade/version.txt"
        touch "$r/root/fwupgrade/waiting.deb"
        reject --force-confold
        test ! -s "$r/run/actions"
        rm "$r/root/fwupgrade/waiting.deb"
        # ZIP 설치기가 남긴 version.txt는 아래 복구 설치를 막지 않는다.
    fi
fi
begin_case "$version-to-$expected"
install_trial "$subject"
check_version "$expected"
if [[ -f /input/recovery.deb ]]; then
    test ! -e "$r/opt/pim/etc/manual-upgrade.sha256"
    cmp original/usr/local/bin/vsd "$r/usr/local/bin/vsd"
    echo "PASS original VSD"
fi
intact
grep -qx '/bin/sync' "$r/run/actions"
if [[ ! -f /input/recovery.deb && $expected != *~rc1 ]]; then
    checker=opt/pim/bin/BG_Check_for_pim.sh
    dpkg-deb --fsys-tarfile "$subject" | tar -xO "./$checker" > packaged-checker
    grep -qx '    /opt/pim/bin/led_ctrl.sh 2>/dev/null' packaged-checker
    sed 's?^    /opt/pim/bin/led_ctrl.sh 2>/dev/null$?    #/opt/pim/bin/led_ctrl.sh 2>/dev/null?' packaged-checker |
        cmp - "$r/$checker"
    echo "PASS cis LED call disabled"
    # 같은 postinst를 pim 모델로 돌리면 패키지 내용이 그대로 남아야 한다.
    cat packaged-checker > "$r/$checker"
    set_model pim-x4
    chroot "$r" /bin/bash -s -- configure "$version" < candidate-control/postinst
    cmp packaged-checker "$r/$checker"
    echo "PASS pim LED call kept"
    set_model cis-a2
fi
# 설치된 두 시작 스크립트에 실제 네트워크와 장치 대신 명령 대역을 제공한다.
cat > "$r/bin/python3" <<'END'
#!/bin/bash
echo "$*" >> /run/boot
case "$2" in
    dev_wlan) echo wlan0 ;;
    daughterboard_type) echo none ;;
esac
END
# /opt/cis/bin 쪽 장치 초기화 도구도 시험 루트에서만 대체한다.
for cmd in automnt.sh init_daughter_gpio.sh; do
    printf '%s\n' '#!/bin/bash' 'exit 0' > "$r/opt/cis/bin/$cmd"
    chmod 755 "$r/opt/cis/bin/$cmd"
done
for cmd in awk iw grep tr mkdir cism wifim disco_react longrun reboot; do
    cat > "$r/bin/$cmd" <<'END'
#!/bin/bash
echo "$0 $*" >> /run/boot
case "$0" in
    */awk) echo none ;;
    */iw) echo wlan0 ;;
    */grep|*/tr) while read -r line; do echo "$line"; done ;;
esac
END
    chmod 755 "$r/bin/$cmd"
done
chmod 755 "$r/bin/python3"
for script in fwdriver cis.sh; do
    chroot "$r" /bin/bash "/opt/cis/bin/$script" start </dev/null
done
grep -q '^/bin/longrun service_start' "$r/run/boot"
if [[ $expected == *wdt4.rollback.rc1 ]]; then
    test "$(grep -cx '/opt/cis/bin/auto_fwupgrade.py --boot' "$r/run/boot")" = 2
elif grep -q auto_fwupgrade "$r/run/boot"; then
    exit 1
fi
if grep -E 'init\.py|update_network|/bin/reboot' "$r/run/boot"; then exit 1; fi
echo 'PASS startup commands'

python3 -B - "$expected" <<'PY'
import json, socket, subprocess, sys, time
expected = sys.argv[1]
legacy = expected == '1.0.0.14+rollback.rc1'
from pathlib import Path
pipe = Path('/trial/board/var/run/vsd.pipe')
assert not pipe.exists()
for attempt in (1, 2):
    if legacy:
        pipe.touch()  # .14의 rc.local이 부팅 시 준비하는 파일
    proc = subprocess.Popen(['chroot', '/trial/board', '/bin/bash', '-c',
        'export LD_LIBRARY_PATH=/usr/local/lib; exec /usr/local/bin/vsd'], stdout=subprocess.DEVNULL)
    try:
        for _ in range(100):
            assert proc.poll() is None, proc.returncode
            try:
                sock = socket.create_connection(('127.0.0.1',10008),timeout=3)
                break
            except ConnectionRefusedError:
                time.sleep(.05)
        else:
            raise TimeoutError('VSD startup')
        with sock:
            for cmd, data in [('GET_INFO',{}),('GET_UPDATE_STATUS',{'DETAIL':True})]:
                sock.sendall(json.dumps({'REQ':cmd,'DATA':data}).encode())
                buf=b''
                while len(buf)<8192:
                    part=sock.recv(4096)
                    assert part
                    buf+=part
                    try:
                        msg=json.loads(buf)
                        break
                    except json.JSONDecodeError:
                        continue
                else: raise AssertionError('incomplete response')
                assert msg['REP']==cmd
                if cmd=='GET_INFO':
                    assert msg['RET']==0 and msg['DATA']['Version']==expected
                    print('boot',attempt,cmd,msg['DATA']['Version'])
                else:
                    assert msg['RET']==2 and msg['DATA']==({} if legacy else dict(STATE='UNKNOWN',SEQ='0',RUNNING=False,ELAPSED_SEC=0))
                    print('boot',attempt,cmd,msg['DATA'])
        assert pipe.is_file()
        pipe.write_text('quit\n')
        assert proc.wait(timeout=6)==0
        assert not pipe.exists()
    finally:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=5)
PY
begin_case reinstall
reject --force-confold
test ! -s "$r/run/actions"
check_version "$expected"
intact
echo "PASS $version -> $expected"
PROBE
