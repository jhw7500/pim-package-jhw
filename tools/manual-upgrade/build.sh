#!/bin/bash
# 전체 모듈 빌드 뒤 release/pim 사본에만 수동 업그레이드 설치기를 적용한다.
set -euo pipefail
profile=$(cd "$(dirname "$0")" && pwd)
cd "$profile/../../release/pim"
version=1.0.0.15
grep -qx 'Package: pim-mp' DEBIAN/control
grep -qx 'Version: 1\.0\.0\.15' DEBIAN/control
install -m 755 "$profile"/{preinst,postinst} DEBIAN/
install -m 644 "$profile/conffiles" DEBIAN/
while read -r file; do
    [[ -f ".$file" && ! -L ".$file" ]]
done < DEBIAN/conffiles
mask_helper=opt/cis/bin/apply_wlan_channel_mask.py
mask_drop_in=lib/systemd/system/netplan-wpa-wlp1s0.service.d/50-pim-channel-mask.conf
install -Dm 755 "$profile/apply_wlan_channel_mask.py" "$mask_helper"
install -Dm 644 "$profile/wlan-channel-mask.conf" "$mask_drop_in"
sha256sum usr/local/bin/vsd opt/cis/bin/{fwdriver,cis.sh,auto_fwupgrade.py} \
    opt/pim/bin/pim_update.sh "$mask_helper" "$mask_drop_in" > opt/pim/etc/manual-upgrade.sha256
# 같은 버전의 일반 DEB와 파일 이름으로 구분한다.
dpkg-deb --root-owner-group --build . "../pim-mp-$version-manual.deb"
