#!/bin/bash
# 전체 모듈 빌드 뒤 release/pim 사본에만 수동 업그레이드 설치기를 적용한다.
set -euo pipefail
profile=$(cd "$(dirname "$0")" && pwd)
cd "$profile/../../release/pim"
version=1.0.0.15~rc1
grep -qx 'Package: pim-mp' DEBIAN/control
grep -qx 'Version: 1\.0\.0\.14' DEBIAN/control
sed -i "s/^Version: .*/Version: $version/" DEBIAN/control
install -m 755 "$profile"/{preinst,postinst} DEBIAN/
install -m 644 "$profile/conffiles" DEBIAN/
while read -r file; do
    [[ -f ".$file" && ! -L ".$file" ]]
done < DEBIAN/conffiles
sha256sum usr/local/bin/vsd opt/cis/bin/{fwdriver,cis.sh,auto_fwupgrade.py} \
    opt/pim/bin/pim_update.sh > opt/pim/etc/manual-upgrade.sha256
dpkg-deb --root-owner-group --build . "../pim-mp-$version.deb"
