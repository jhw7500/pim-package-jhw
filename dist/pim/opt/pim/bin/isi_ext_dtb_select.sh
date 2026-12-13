#!/bin/bash
# 설치(postinst) 때 부트 파티션의 imx8mp-evk.dtb 를 고른다.
#
#   isi_ext_dtb_select.sh <부트 파티션을 마운트한 디렉터리>
#
# postinst 가 /opt/pim/boot/imx8mp*.dtb 를 복사한 뒤에 부른다. 패키지의 imx8mp-evk.dtb 는 ISI 를
# 외부 모듈 imx8_isi_ext 의 이름으로 가리킨다. 그 모듈이 이 커널에 올라가지 않으면(커널 빌드가
# 달라 심볼 CRC 가 안 맞는 등) 그 dtb 로 부팅한 장비는 ISI 를 무는 드라이버가 없어 카메라가 하나도
# 안 뜬다. 그래서 모듈이 올라가는지 먼저 보고, 안 되면 내장 ISI 판을 같은 이름으로 덮어쓴다.
#
# 시험 적재는 안전하다: 모듈은 init 에서 플랫폼 드라이버 셋만 등록하고 심볼을 내보내지 않는다.
# 지금 부팅한 dtb 가 내장 ISI 이름이면 모듈이 물 장치가 없으므로 바로 내린다.
#
# 아래 ISI_EXT_* 환경변수는 시험(test/package/isi_ext_dtb_select_test.py)이 쓰는 것이다.
# 설치 때는 설정하지 않으며 기본값이 실제 경로다.
set -u

boot=${1:?usage: isi_ext_dtb_select.sh <boot-dir>}
ko=${ISI_EXT_KO:-/opt/pim/driver/imx8_isi_ext.ko}
fallback=${ISI_EXT_FALLBACK_DTB:-/opt/pim/boot/builtin-isi/imx8mp-evk.dtb}
sysmod=${ISI_EXT_SYSFS_MODULE:-/sys/module/imx8_isi_ext}
insmod=${ISI_EXT_INSMOD:-insmod}
rmmod=${ISI_EXT_RMMOD:-rmmod}

if [ -d "$sysmod" ]; then
    echo "imx8_isi_ext is loaded: keep the ISI-ext imx8mp-evk.dtb"
    exit 0
fi
if "$insmod" "$ko"; then
    "$rmmod" imx8_isi_ext || echo "WARNING: rmmod imx8_isi_ext failed, it stays loaded until reboot" >&2
    echo "imx8_isi_ext load test passed: keep the ISI-ext imx8mp-evk.dtb"
    exit 0
fi
echo "WARNING: imx8_isi_ext load test failed: install the built-in ISI imx8mp-evk.dtb" >&2
cp "$fallback" "$boot/imx8mp-evk.dtb"
