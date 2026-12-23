# pim-mp 1.0.0.15 수동 업그레이드

이 프로필은 기존 장비에서 인증과 네트워크 설정을 유지하면서 VSD와 업데이트 경로를 교체한다.
기존 15초 watchdog 설정과 서비스 순서를 유지한다. 신규 설치, 자동 배포, ZIP 및 TAR 설치에는 사용하지 않는다.

## 대상 선택

수동 설치는 설치 전 버전이 `1.0.0.14`, `1.0.0.14+wdt4`, `1.0.0.15~rc1`인 장비에서만 진행된다.
업그레이드 전에 `dpkg-query -W pim-mp`로 **설치 전 버전**을 기록한다.

모델은 `/etc/cts/model_info.json`의 `model_name`으로 확인한다. `cis-a2`, `cis-a4`, `cis-c2`, `pim-a2`, `pim-a4`,
`pim-c2`, `pim-x2`, `pim-x4`가 아니거나 파일을 읽지 못하면 녹화를 멈추기 전에 설치를 거부한다.
cis 모델에서는 일반 설치기와 같이 `/opt/pim/bin/BG_Check_for_pim.sh`의 `led_ctrl.sh` 호출을 주석으로 바꾼다.
그래서 cis 장비에서는 이 파일이 DEB 내용과 다르다. cis 장비의 실제 LED 동작은 아직 확인하지 않았다.

**1.0.0.14 장비에서는 설치가 거부되면 모델 파일이 바뀔 수 있다.** 거부 이유와 관계없이 되감기 때 1.0.0.14의
`postinst`가 `model_info.json`을 debconf의 모델로 다시 쓴다. 그래서 모델 때문에 거부된 뒤에도 같은 명령을 다시
실행하면 통과할 수 있다. 설치 전에 실제 장비 모델과 `model_name`을 기록하고, 거부되면 다시 시도하기 전에 둘을 대조한다.
다르면 `/opt/cis/bin/init_model.sh <모델>`로 파일을 맞춘 뒤 설치한다.

## rc1 복구 DEB

아래 복구 DEB는 보드에서 확인한 rc1 DEB(아래 `개발 및 격리 시험`의 SHA-256) 전용이다. 1.0.0.15의 복구 DEB는 만들지 않는다.
rc1을 설치할 때는 해당 행의 복구 DEB를 별도로 보관한다. rc1 설치가 끝나면 현재 버전만으로 출발 버전을 구별할 수 없다.

| 설치 전 버전 | 복구 파일 | 확인 범위 |
|---|---|---|
| `1.0.0.14+wdt4` | `pim-mp-1.0.0.14+wdt4.rollback.rc1.deb` | 정상 전환은 실보드 1대에서 확인했고 복구는 격리 시험을 통과했다. |
| `1.0.0.14` | `pim-mp-1.0.0.14+rollback.rc1.deb` | 정상 전환과 복구 모두 격리 시험만 통과했다. |

wdt4 복구본은 원본의 데이터 파일과 링크 331개를 모두 복원한다. 기본 .14 복구본은 원본 VSD를 복원하고
`cis.sh`와 `fwdriver`의 기동 시 자동 업데이트·인증 및 네트워크 초기화 호출을 제외한다.
기본 .14 복구본의 `cis.sh`는 부팅 때 WLAN이 없어도 재부팅하지 않는다. 이때 `cism`, `wifim`, `disco_react`, `longrun` 같은
cis 서비스가 뜨지 않으므로 무선 장치를 확인한 뒤 재부팅한다.
두 복구본 모두 버전에 `rollback.rc1`이 남는다. 이 상태에서는 rc1과 1.0.0.15 모두 수동 설치할 수 없다.
rc1과 두 복구본은 모델을 확인하지 않으며 cis 모델의 LED 처리도 하지 않는다. cis 장비에 설치하면 `led_ctrl.sh` 호출이 켜진다.
rc1이 설치된 cis 장비는 1.0.0.15 수동 DEB로 올리면 이 호출이 다시 꺼진다.

## 설치 전후 점검

1. SSH 단절에 대비해 독립 직렬 콘솔과 부트 복구 수단을 확인한다. 인증·네트워크·모델 설정과 기존 실행 파일을
   장치 안에 접근 제한한 상태로 백업한다. 배포 묶음에서 `sha256sum -c SHA256SUMS`로 파일을 확인한다.
2. 기존 녹화, SD 쓰기, watchdog, VSD 상태와 `dpkg --audit` 결과를 기록한다.
   `/root/fwupgrade`의 미완료 업데이트나 대기 파일을 먼저 확인한다. 녹화 중단이 허용된 시간에 진행한다.
3. 수동 설치 명령은 `dpkg --force-confold -i ./pim-mp-1.0.0.15-manual.deb`이다.
   같은 버전의 일반 DEB(`pim-mp-1.0.0.15.deb`)는 설정과 비밀번호를 초기화하므로 수동 업그레이드에 쓰지 않는다.
   카메라와 SD 서비스 정지 중 오류가 나면 이미 멈춘 서비스의 복귀 여부를 확인한다.
   설치가 실패하면 재부팅 전에 로그와 dpkg 상태를 확인한다.
   설치 마지막의 실행 파일 sha256 확인이 실패하면 `pim-mp 1.0.0.15`가 half-configured로 남는다.
   `dpkg --configure pim-mp`는 같은 확인을 다시 돌릴 뿐 파일을 다시 쓰지 않는다. 1.0.0.15의 복구 DEB는 없다.
   같은 수동 DEB 재설치는 시도하지 않는다. 설치는 거부되지만 되감기 뒤 dpkg 상태가 `install ok installed`로 바뀌고
   `dpkg --audit` 경고도 사라져, 손상된 실행 파일이 그대로인데 정상처럼 보인다. 손상 여부는 dpkg 상태가 아니라
   `(cd / && sha256sum -c opt/pim/etc/manual-upgrade.sha256)` 결과로 판단한다. 일반 DEB를 쓰지 말고 그 결과와 dpkg
   상태를 기록한 채 장치를 그대로 둔다. 이 상태를 받는 수정 수동 DEB로 다시 설치한다.
4. 설치 성공 후 `dpkg --audit`, 설정 대조 및 `(cd / && sha256sum -c opt/pim/etc/manual-upgrade.sha256)`을 확인한다.
   정상 재부팅 후 SSH, 실행 중인 VSD 버전, watchdog, SD 쓰기와 두 채널의 새 녹화 파일을 확인한다.
   재부팅 직후 `GET_UPDATE_STATUS`의 `UNKNOWN`은 설치 성공을 증명하지 않는다.
5. rc1 장비의 복구가 필요하면 기록한 출발 버전에 해당하는 DEB에만 `dpkg --force-confold -i`를 적용한다.
   격리 시험은 rc1의 installed, unpacked, half-configured 상태를 다뤘다. 부팅 불능이나 dpkg 데이터베이스 손상은
   별도의 현장 복구가 필요하다. wdt4 복구 후에는 기존 자동 업데이트 탐색이 다시 동작한다.
   그래서 wdt4 복구본은 `/root/fwupgrade`에 `_backup_`으로 시작하는 항목과 ZIP 설치기가 남기는 일반 파일
   `version.txt` 말고 다른 항목이 있으면 설치를 거부한다.

rc1의 실보드 정상 전환 한 번에서 SSH는 재부팅 요청 약 31초 뒤에 확인됐다. 설치와 부팅이 걸친 세 구간의 저장 분량은
채널당 연속 녹화 기준보다 114초 부족했고 다음 분에는 두 채널 모두 60초·900프레임을 저장했다.
이 수치는 손실 상한을 보장하지 않는다.

## 앱에서 네트워크나 설정 파일을 바꿀 때

수동 DEB를 설치한 장비에는 표식 `/opt/pim/etc/manual-upgrade.sha256`이 있다. 이 장비에서는 앱이 네트워크 설정을
바꾸거나 설정 파일을 올려도 VSD가 `init.py`를 부르지 않고 `update_network.py`만 부른다. `init.py`는 인증값을 다시
쓰거나, 필수 키가 빠진 설정 파일을 백업이나 기본 설정으로 바꿀 수 있기 때문이다.
그래서 설정 파일을 올릴 때는 다음을 직접 확인한다.

- 올린 파일의 값은 이 장비에 맞게 고쳐지지 않는다. 다른 장비의 파일을 올릴 때는 다음 값을 이 장비에 맞춘다.
  - `device_id`: 무선 장치 MAC 주소에서 `:`를 뺀 12자리
  - `NETWORK.WLAN0`의 `identity`와 인증값: 장비마다 값이 다른 무선 망이면 이 장비의 값. 다른 장비의 값이 남으면
    무선 접속이 끊길 수 있다.
  - `VHL_CAM`: 이 장비의 최대 채널 수를 넘는 채널은 `enable`을 `false`로 둔다.
  - `SENSORS`: 보조 보드가 있는 모델이면 그 보드에 맞는 값
- `fw_version`, `mainboard_version`도 올린 파일의 값이 그대로 남는다.
- VSD는 필수 키가 빠진 파일도 백업으로 바꾸지 않는다. 올리기 전에 내용을 확인한다. 다만 JSON이 깨졌거나 `VHL_CAM`이
  없는 `edgeconf_pim.json`은 다음 부팅 때 `pim-config-guard`가 백업이나 기본 설정으로 바꾼다.

VSD는 올린 파일을 이름과 관계없이 `edgeconf_pim.json`으로 저장한다. 다른 이름으로 두면 다음 부팅 때 예전 설정이 되살아난다.

이 동작은 이슈 #328을 고친 뒤에 만든 수동 DEB부터다. 그 전에 만든 1.0.0.15 수동 DEB는 설정 파일을 올리면
`init.py`를 부른다.

## 부팅 때 WLAN이 없을 때

수동 DEB는 `netplan-wpa-wlp1s0.service`가 시작할 때 `NETWORK.WLAN0`의
`chmask`와 `mask_freq`를 Netplan의 런타임 WPA 설정에 반영한다.
별도의 스캔 설정과 기존 인증 정보는 보존한다. 설정을 읽지 못하거나 마스크를
적용하지 못하면 해당 유닛의 저널에 진단을 남기고 WPA 기동을 중단한다.
반영하는 중에 Netplan이 설정을 다시 만들면 새 설정을 읽어 최대 5회 시도한다.
손상된 `edgeconf`를 먼저 복구하도록 `pim-config-guard.service`가 끝난 뒤 반영한다.
운영 중에 마스크를 끄면 `update_network.py`가 Netplan을 다시 적용하며, 이때 WLAN이 한 번 끊겼다가 붙는다.

수동 업그레이드 뒤에는 부팅 때 60초 안에 WLAN 장치가 보이지 않으면 연속 3회까지 재부팅한다.
횟수는 `/var/lib/pim-cis/wlan_reboots`에 남고, WLAN을 찾은 부팅에서 지운다.
3회를 넘기거나 횟수를 저장하지 못하면 재부팅하지 않는다. 이때 `cism`, `wifim`, `disco_react`, `longrun` 같은
cis 서비스가 뜨지 않으므로 무선 장치를 확인한 뒤 이 파일을 지우고 재부팅한다.
이 제한은 부팅 때 장치가 없는 경우에만 적용한다. 운영 중 연결 확인 실패에 따른 재부팅은 기존 동작 그대로다.

## 개발 및 격리 시험

별도 작업본의 저장소 루트에서 아래 명령을 실행한다. 전체 빌드는 release 디렉터리를 다시 만든다.

```bash
PIM_PACKAGE_PROFILE=manual-upgrade PIM_VERIFY_BINARIES=strict \
  PIM_GLIBC_GATE=strict PIM_MAX_GLIBC=2.31 ./docker/build.sh
bash test/package/manual_upgrade_test.sh
bash test/package/manual_upgrade_test.sh release/pim-mp-1.0.0.15-manual.deb --from "$rc"
bash test/package/manual_upgrade_test.sh release/pim-mp-1.0.0.15-manual.deb --from "$base14"
```

인자가 없는 시험의 1.0.0.14는 설치 스크립트가 없는 빈 대역이다. `--from`은 실제 DEB에서 1.0.0.15로 올리는 경우를
시험한다. `$rc`는 아래 rc1 DEB, `$base14`는 1.0.0.14 일반 DEB(복구 생성기가 해시를 고정한 원본)를 가리킨다.

보드에서 확인한 rc1 DEB의 SHA-256은 `bdca54860f463ac385c8f68b5bc2bcb4372916d582fdd17addfab2d006797fe8`이다.
이 DEB는 #276·#297 카메라 복구 수정이 들어가기 전 기준에서 빌드했다. 1.0.0.15 프로필은 rc1을 더 이상 만들지 않는다.
복구 생성기는 검증한 rc1과 기존 원본 DEB의 해시를 고정한다.
아래 변수는 검증한 rc1, 출발 버전의 원본 DEB, 비어 있는 출력 디렉터리, 생성한 복구 DEB의 경로를 가리킨다.

```bash
python3 tools/manual-upgrade/build_rollback.py "$rc" "$original" "$output"
for state in installed unpacked half-configured; do
    bash test/package/manual_upgrade_test.sh "$rc" --rollback "$original" "$recovery" "$state" || exit 1
done
```
