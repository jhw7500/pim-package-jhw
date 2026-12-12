#!/bin/bash
# 기본 부팅 dtb(imx8mp-evk.dtb)에서 #287 의 두 판을 만든다.
#
#   tools/make_isi_dtbs.sh <원본 dtb> <외부 ISI 판> <내장 ISI 판>
#
# 두 판 모두 두 MIPI 수신부의 csis-hs-settle 을 40 으로 바꾼다(4채널 FHD 50 시험 구성).
# 외부 ISI 판은 ISI 노드와 그 아래 cap_device·m2m_device 의 compatible 을 외부 모듈
# imx8_isi_ext 의 이름으로 바꿔, 커널 내장 ISI 드라이버 대신 그 모듈이 장치를 문다.
# 내장 ISI 판은 compatible 을 그대로 두며, 설치 때 외부 모듈이 올라가지 않는 장비에 깐다
# (dist/pim/opt/pim/bin/isi_ext_dtb_select.sh).
#
# 두 수신부의 클럭(266 MHz)은 원본에 이미 들어 있어 건드리지 않는다.
# fdtput(device-tree-compiler)이 필요하다. 바이트가 아니라 dtc 로 되푼 dts 로 대조한다 —
# fdtput 은 새 문자열을 문자열 표 끝에 붙여 같은 내용이라도 바이트 배치가 다를 수 있다.
set -euo pipefail

[ $# -eq 3 ] || { echo "usage: $0 <source.dtb> <isi-ext.dtb> <builtin-isi.dtb>" >&2; exit 2; }
src=$1 ext=$2 builtin=$3
cam=/soc@0/bus@32c00000/camera

cp "$src" "$ext"
cp "$src" "$builtin"
for f in "$ext" "$builtin"; do
    fdtput -t i "$f" "$cam/csi@32e40000/port@0/endpoint" csis-hs-settle 40
    fdtput -t i "$f" "$cam/csi@32e50000/port@1/endpoint" csis-hs-settle 40
done
for n in isi@32e00000 isi@32e02000; do
    fdtput -t s "$ext" "$cam/$n" compatible cantops,imx8mp-isi-ext cantops,imx8mn-isi-ext
done
fdtput -t s "$ext" "$cam/isi@32e00000/cap_device" compatible cantops,imx-isi-capture-ext
fdtput -t s "$ext" "$cam/isi@32e00000/m2m_device" compatible cantops,imx-isi-m2m-ext
fdtput -t s "$ext" "$cam/isi@32e02000/cap_device" compatible cantops,imx-isi-capture-ext
