# PIM Package Changelog

## 최신 변경사항 (2026-12-13) — 1.0.0.13 / 4채널 FHD 50 구성 2단계: gstApp 의 G2D 복사 (이슈 #287)

- 전달 패키지를 `pim-mp 1.0.0.13`로 올렸다. `dpkg --compare-versions 1.0.0.13 gt 1.0.0.12`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.13` 줄을 더했다.
- **왜 바꾸나**: 두 카메라가 한 장의 넓은 프레임으로 들어오는 구성에서 G2D 묶음 단계가 YUY2 를 RGBx 로 바꾸고
  인코더가 다시 YUV 로 바꿨다. 4채널 FHD 30 을 넘으면 이 G2D 경로가 한도였다. 2단계는 1.0.0.12 의 링크 구성 위에서
  이 변환을 색 변환 없는 복사로 바꾼다.
- **gstApp `6eeae87`**(직전 `a6701b5`): 코드 변경은 jhw7500/gstApp#172(gstApp 이슈 #168) 하나다. 쌍의 두 채널이
  켜져 있고, 인코더가 G2D 로 잘라내고, 글자 덧씌움이 없고, `dual_enc` 가 꺼져 있으면(캡처가 direct YUV 없이 켜져 있으면
  `capture.g2d_crop` 이 켜져 있고 캡처 인코더가 raw·png 가 아니어야 한다) G2D 묶음 단계가 카메라 YUY2 를
  RGB16 으로 표기해 복사하고, 인코더 입력을 다시 YUY2 로 표기하며 `colorimetry=bt601` 을 적는다. 조건이 맞지 않는
  쌍은 시작 때 이유를 한 번 남기고 RGBx 경로를 쓰며, `VHL_CAM.g2d_copy: false` 도 RGBx 경로를 쓴다. 복사 경로의 녹화와
  스트림은 전체 범위(`pc`) 대신 제한 범위(`tv`)로 표기된다. 표기를 따르는 플레이어에서는 색이 같다. direct YUV 캡처는
  바뀌지 않았고, 그 JPEG 범위 문제는 jhw7500/gstApp#171 에서 다룬다.
- **edgeconf `VHL_CAM.g2d_copy`**: 기준 파일에 `"g2d_copy": true` 를 더해 런타임 설정 검사가 이 키를 불리언 필수로 본다.
  키가 없는 장비 설정은 카메라 시작 때 기준값으로 `true` 를 채우고(파일은 그대로), 설치 때 `update_edgeconf.sh` 도
  `true` 를 넣는다. 명시한 `false` 는 그대로 둔다. gstApp 의 기본값도 `true` 라 키가 있든 없든 동작은 같다.

## 최신 변경사항 (2026-12-12) — 1.0.0.12 / 4채널 FHD 50 구성 1단계: 링크·외부 ISI·hs-settle 40 (이슈 #287)

- 전달 패키지를 `pim-mp 1.0.0.12`로 올렸다. `dpkg --compare-versions 1.0.0.12 gt 1.0.0.11`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.12` 줄을 더했다.
- **왜 바꾸나**: 4채널 FHD 50 을 사양 안에서 받은 구성(역직렬화기 CSI 출력 1000, 수신부 266 MHz, hs-settle 40, ISI
  패닉 인터럽트 끔)을 패키지 한 판으로 싣는다. 2단계(gstApp 의 A1 경로)는 이 판 위에 따로 얹는다.
- **max9296 `33fe190`**(직전 `2ef82e5`): 소스 차이는 세 가지다. #120 은 FSYNC 펄스를 절대 시각 격자에 실시간 우선순위로
  내고(`fsync_grid`, 기본 1) 모든 모드에서 AP1302 트리거 불일치 한도를 0 으로 쓴다(`trigger_no_skip`, 기본 1). #126 은
  `csi_rate` 매개변수다(10 이면 역직렬화기 CSI 출력을 레인당 1000 Mbps 로 내고 `0x0331` 을 `0xA0` 으로 쓴다). #128 은
  `0x0331` 행이 없는 단일 채널 표에도 `0x0320` 행 뒤에 `0x0331=0xA0` 을 더 써서, 역직렬화기마다 카메라 하나인 2채널
  구성(ch1·ch3)도 hs-settle 40 에서 프레임을 받게 한다.
- **펌웨어·옵션**: `/lib/firmware/v4l-ap1302-ar0234-450c.fw` 를 더하고(제품 펌웨어 파일은 그대로),
  `/etc/modprobe.d/max9296.conf` 가 `firmware=v4l-ap1302-ar0234-450c.fw csi_rate=10` 을 준다. 부팅과 복구 재적재가 모두
  `modprobe max9296` 이라 둘 다 적용된다.
- **외부 ISI 모듈**: `/opt/pim/driver/imx8_isi_ext.ko`(내장 ISI 드라이버를 옮기고 Y/U/V 패닉 인터럽트를 켜지 않게 고친 것)를
  postinst 가 `/lib/modules/<커널>/extra/` 에 넣고 필요할 때 `depmod -a` 한다. ISI 를 `-ext` 이름으로 가리키는 dtb 로
  부팅했을 때만 적재된다. 하드 리셋은 1.0.0.11 이후 병합된 변경으로 이미 ISI 드라이버 이름을 dtb 에서 골라 쓴다.
- **dtb**: 기본 부팅 dtb `imx8mp-evk.dtb` 만 바꿨다 — 두 수신부의 `csis-hs-settle` 13→40, ISI 와 그 자식 노드의
  compatible 을 외부 모듈 이름으로. 변형 dtb 다섯 개는 그대로다. 두 판은 `tools/make_isi_dtbs.sh` 로 1.0.0.11 판에서 만든다.
- **설치 때 고르기**: postinst 가 dtb 를 복사한 뒤 `/opt/pim/bin/isi_ext_dtb_select.sh` 를 부른다. 외부 모듈이 이미
  올라와 있거나 insmod 시험이 통과하면(곧바로 rmmod) 그대로 두고, 실패하면 `/opt/pim/boot/builtin-isi/imx8mp-evk.dtb`
  (내장 ISI 이름, hs-settle 40)로 부트 파티션의 `imx8mp-evk.dtb` 를 덮는다. 이때 max9296 옵션은 그대로 적용된다.
- **다른 dtb 로 부팅하는 보드**: postinst 는 U-Boot 가 읽는 dtb 이름을 바꾸지 않는다. U-Boot 가 다른 파일(예:
  `imx8mp-evk-test.dtb`, 또는 hs-settle 13 그대로인 변형 dtb 다섯 개)을 읽는 보드는 이 패키지의 hs-settle 40 을 받지
  못하고, 위 max9296 옵션은 그대로 걸린다. CSI 출력 1000 과 hs-settle 13 조합은 재지 않았다. 그런 보드는 활성 파일을
  백업하고 패키지의 `imx8mp-evk.dtb` 를 그 이름으로 복사한 뒤 재부팅한다(아래 설치 확인에서 한 방법).
- **테스트**(호스트): `test/package/isi_ext_dtb_select_test.py`(새 시험 5개), `python3 tools/verify_binaries.py --strict`,
  `test/tools/run_all.sh`, `test/test_iim42652_package.sh`, `test/ord/version_query_test.sh`,
  `test/camera_health/systemd_recovery_contract_test.py`.
- **설치 확인**(개발 보드 한 대. 이 보드는 U-Boot 가 `imx8mp-evk-test.dtb` 를 읽으므로 설치 뒤 그 자리에 패키지의
  `imx8mp-evk.dtb` 를 복사해 부팅했다):
  - 1.0.0.11 에서 첫 빌드(max9296 `42d41a7`)로 올렸다. `dpkg -i` 종료 코드 0, `dpkg --audit` 출력
    없음, 외부 ISI 적재 시험 통과. 모듈은 `/lib/modules/<커널>/extra/` 에 들어가고 옵션 파일과 450c 펌웨어가 깔렸다.
    재부팅 뒤 ISI 두 개가 `mxc-isi-ext` 에 묶였고 두 수신부 hs-settle 40, 450c 펌웨어가 적재됐다. 그러나 보드의 원래
    설정(ch1·ch3 2채널 1920×1080 15fps, 역직렬화기마다 카메라 하나)에서 ISI 인터럽트가 0 이었다. #128 이 고친 결함이다.
  - `33fe190` 으로 다시 빌드한 판(커밋 `6e5acac` 트리를 `./docker/build.sh` 로 빌드한 `pim-mp-1.0.0.12.deb`, sha256
    `ef2ba53694dd…`. 첫 빌드와 322개 파일 가운데 `opt/pim/driver/max9296.ko` 하나만 다르다)을 첫 빌드 위에 설치했다.
    종료 코드 0, `dpkg --audit` 출력 없음, 적재 시험 통과. 재부팅 뒤 원래 설정에서 ISI 가 포트마다 15fps 를 받았다.
  - 제품 모드 6개(4채널, 제품 앱 코드를 그대로 빌드한 대조 실행 파일, H.265 2048 kbps, 자동 노출, 앱 추적 240초): 모두
    올라왔다. 받은 fps 는 1280×720 30fps 30.00, 1920×1080 15fps 15.00, 1920×1080 30fps 29.97~29.98, 1280×720 60fps
    59.93~59.94, 640×360 60fps 60.00, 640×360 120fps 119.60~119.63 이다. CPU(4코어 = 100%, 62초씩 두 번)는 보드
    14.2~29.1%, gstApp 3.5~16.4% 로 1.0.0.11 에서 같은 실행 파일로 잰 값과 같은 수준이다. 커널 경고는 640×360 120fps 의
    `over mode max 60` 2줄뿐이다.
  - 앱 시작 12번씩: 원래 설정과 4채널 1920×1080 30fps 에서 각각 12번 모두 두 역직렬화기의 `0x0320=0x2a`·`0x0331=0xa0`
    을 되읽었고, 수신 오류 0, 녹화 파일 검사 실패 0 이었다. 4채널은 매번 ISI 포트당 29.8~30.1fps 였다.
  - 4채널 1920×1080 50fps(2단계의 A1 시험 앱, H.265 2048 kbps, 자동 노출, 앱 추적 240초, 여섯 번): 모두 첫 시도에
    올라왔고 수신 오류 0, 포트별 받은 fps 48.55~49.84, CPU 보드 28.0~37.7%·gstApp 12.1~12.6% 다. 녹화 단계에서 복제로
    채운 프레임은 채널별 0.32~2.94% 로, 패키지에 넣기 전 같은 구성으로 잰 여섯 번(0.25~1.48%)보다 두 번(2.57%·2.94%)이
    높았다. 원인은 가르지 않았다. dtb 는 그때 쓴 시험 dtb 와 디컴파일 결과가 같고, ISI 모듈은 코드 섹션이 같다. 2단계에서
    다시 잰다.
  - 내장 ISI 판 대체 경로: 보드의 임시 폴더에서 잘린 모듈로 `isi_ext_dtb_select.sh` 를 돌리면 `insmod` 가 실패하고 사본의
    `imx8mp-evk.dtb` 가 `builtin-isi/imx8mp-evk.dtb` 로 바뀌었다. 모듈이 올라와 있는 실제 경로에서는 그대로 두었다. 내장
    ISI 판으로 부팅하면 ISI 가 내장 `mxc-isi` 에 묶이고(외부 모듈은 올라오지 않음) 두 수신부 hs-settle 40, max9296 옵션도
    그대로였다. 원래 설정에서 ISI 포트마다 15fps, 수신 오류 0, 녹화 파일 검사 실패 0 이었다. 패키지 dtb 로 되돌려
    부팅해도 같았다.

## 최신 변경사항 (2026-12-07) — 1.0.0.11 / 패키지에 싣는 드라이버 가이드를 1.0.0.10 동작에 맞춘다 (이슈 #284)

- 전달 패키지를 `pim-mp 1.0.0.11`로 올렸다. `dpkg --compare-versions 1.0.0.11 gt 1.0.0.10`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.11` 줄을 더했다.
- **왜 바꾸나**: `build.sh` 가 `/opt/pim/docs/` 에 넣는 `docs/max9296/V4L2_CTRL_GUIDE.md` 는 1.0.0.9·1.0.0.10 에서
  바뀌지 않아, 1.0.0.10 이 실은 드라이버(max9296 `2ef82e5`)의 fps 동작과 다른 네 곳이 남아 있었다. 1.1절 표는 열 이름이
  "드라이버 요청 상한"이고 1280×720 을 30 으로 적었다(드라이버 모드 표는 60). 3.3절은 "모드가 허용하지 않는 FPS는 계속
  `-EINVAL`로 거부한다", 3.6절은 "1920x1080, 1280x720: 최대 30 FPS" 였다. 패키지 사본에만 있는 5.0절은 "운영 FPS
  상한은 FHD/HD 30, 360p 120이다" 였다.
- **바꾼 것**: 네 곳을 드라이버 동작에 맞췄다. 모드 표 최대(1920×1080 30, 1280×720 60, 640×360 120)를 넘는 요청은
  120 까지 커널 경고(`over mode max`)를 남기고 진행하고, 0 과 121 이상은 `-EINVAL` 로 거부한다. 노출 쓰기 경고는 모드와
  무관하게 31~120 FPS 에서 난다(`max9296_360p_policy.h` 의 `max9296_exposure_policy_decision`). 5.0절은 "모드 표 최대
  FPS는 FHD 30, HD 60, 360p 120이다(1.1절)" 로 고쳤고, 패키지 사본에만 있는 절의 나머지는 그대로 두었다.
- **바뀌지 않은 것**: 드라이버·gstApp 바이너리, 설정 파일과 기준 설정, 패키지 스크립트. 동작은 1.0.0.10 과 같다.
- **테스트**(호스트): `test/ord/version_query_test.sh` 와 `test/camera_health/systemd_recovery_contract_test.py` 가 통과한다.
- **설치 확인**(개발 보드 한 대, 1.0.0.10 제품 상태에서 시작): 커밋 `d795df5` 트리를 `./docker/build.sh` 로 빌드한
  `pim-mp-1.0.0.11.deb`(sha256 `77102eab9d4f…`)를 썼다. 같은 방법으로 빌드한 1.0.0.10 과 견주면 317개 파일 가운데
  `DEBIAN/control` 과 `opt/pim/docs/V4L2_CTRL_GUIDE.md` 둘만 다르고, 패키지 안 가이드는 저장소 파일과 같다. 카메라가
  도는 중에(2채널 1920×1080 15fps H.265) `dpkg -i` 종료 코드 0, `dpkg --audit` 출력 없음, 설정 파일 186개 경로 가운데
  값이 달라진 것은 0개다. 설치 뒤 `/opt/pim/docs/V4L2_CTRL_GUIDE.md` 는 저장소 파일과 같고, gstApp 과 max9296 파일은
  1.0.0.10 그대로다. 설치 직후와 30초 뒤 모두 `cam-operate`·`ord` 는 inactive 이고 gstApp 은 없었다(1.0.0.10 을 설치할
  때와 같다). 재부팅 뒤 돌던 gstApp 과 적재된 max9296 이 1.0.0.10 빌드였고, 닫힌 녹화 파일 두 개가 `hevc`(Main,
  1920x1080, 15/1) 였다.

## 최신 변경사항 (2026-12-07) — 1.0.0.10 / fps 상한을 max9296 드라이버 한 곳에 둔다 (이슈 #282)

- 전달 패키지를 `pim-mp 1.0.0.10`로 올렸다. `dpkg --compare-versions 1.0.0.10 gt 1.0.0.9`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.10` 줄을 더했다.
- **왜 바꾸나**: 1.0.0.9 까지는 fps 를 세 군데에서 막았다. gstApp 은 켜진 채널의 fps 합계가 해상도별 한도
  (640×360·1280×720 240, 1920×1080 180)를 넘거나 채널 fps 가 해상도별 상한(640×360 120, 1280×720 60,
  1920×1080 30)을 넘으면 시작하지 않았고, max9296 드라이버도 모드 표의 최대 fps 를 넘는 준비 요청을 `-EINVAL` 로
  거부했다. 그래서 4채널 640×360 120fps(합계 480) 같은 구성이 뜨지 않았다. 센서(AR0234) 정격인 120fps 를 채널당
  상한으로 두고, 그 판단을 드라이버 한 곳에 모았다.
- **바꾼 것**:
  - `max9296.ko`: max9296 `2ef82e5` 빌드. 모드 표의 최대 fps 를 넘는 요청도 120 까지는 커널 경고(`over mode max`)를
    남기고 진행한다. 0 과 121 이상은 준비 요청·프레임 간격 설정·형식 설정에서 `-EINVAL` 로 거부한다. 직전
    배포본(`172a76a`) 이후 드라이버 소스를 바꾼 커밋은 이 변경의 세 개뿐이다.
  - `gstApp`: gstApp `a6701b5` 빌드. 채널 fps 합계 한도와 해상도별 채널 fps 상한을 지웠다. 지원하지 않는 해상도,
    fps 0, 두 CSI 의 fps 가 다른 설정은 전처럼 거부한다. 직전 배포본(`1a07588`) 이후 소스 변경은 이것뿐이다.
  - `.github/binary-manifest.json`: 두 항목의 sha256·크기·출처 커밋·설명을 갱신하고, 드라이버 필수 문자열에
    `over mode max` 를 더했다.
- **업그레이드하면 달라지는 것**: 설정 파일은 바뀌지 않는다. 전에는 gstApp 이 시작하지 않던 구성(예: 4채널
  640×360 120fps, 1280×720 61~120fps, 1920×1080 31~120fps)이 시작한다. 모드 표의 최대 fps(640×360 120,
  1280×720 60, 1920×1080 30)를 넘긴 구성은 실제 fps 가 요청보다 낮을 수 있고, 그것을 알려 주는 것은 커널 로그의
  `over mode max` 경고뿐이다. 검증한 제품 사양은 그대로 4채널 1920×1080 30fps 다.
  - 패키지의 런타임 설정 검사(`camera_runtime_config.py`)는 fps 1~1000 을 받고, 0 과 1000 초과는 카메라 시작 때
    런타임 문서를 만들면서 거부한다(이 검사는 바뀌지 않았다). 121~1000 을 적으면 드라이버가 준비 요청을 거부하고
    gstApp 은 시작하지 않는다. 1.0.0.9 에서도 해상도별 상한을 넘는 설정은 gstApp 이 시작하지 않았다(그때는 gstApp 이
    드라이버에 요청하기 전에 거부했다). 이 경우 카메라 감시 데몬의 복구 동작은 이 판에서 확인하지 않았다.
- **바뀌지 않은 것**: 기준 설정(`edgeconf_pim_base.json`)과 `update_edgeconf`, 기본 코덱(H.265), 위 런타임 설정 검사와
  나머지 패키지 스크립트. `cam_fps_stack.sh` 는 설정 fps 를 측정 판정에만 쓴다.
- **테스트**(호스트):
  - 빌드 대조: 직전 배포본과 같은 경로에 깨끗한 소스를 두고 `./make-for-imx8` 로 `172a76a`·`1a07588` 을 빌드하면
    직전 배포본과 sha256 이 같았다. 같은 방법으로 `2ef82e5`·`a6701b5` 를 빌드해 실었다. 오류는 0건, 경고 수는 대조
    빌드와 같다(드라이버 15, gstApp 8).
  - `python3 tools/verify_binaries.py --strict`: 모든 항목이 목록과 일치한다.
  - `strings`: 목록의 필수 문자열이 모두 있다. 드라이버에 `over mode max` 가 있다. gstApp 의 합계 한도 거부 문구
    (`max fps over`)는 직전 배포본 빌드에 1건, 새 빌드에 0건이다.
  - `test/ord/version_query_test.sh` 와 `test/camera_health/systemd_recovery_contract_test.py` 가 통과한다.
- **설치 확인**(개발 보드 한 대, 1.0.0.9 제품 상태에서 시작): 커밋 `deb7c1e` 트리를 `./docker/build.sh` 로 빌드한
  `pim-mp-1.0.0.10.deb`(sha256 `aecdce8b975b…`)를 썼다. 같은 방법으로 빌드한 1.0.0.9 와 견주면 317개 파일 가운데
  `DEBIAN/control`, `opt/pim/driver/max9296.ko`, `usr/local/bin/gstApp` 셋만 다르다. 카메라가 도는 중에(2채널
  1920×1080 15fps H.265) `dpkg -i` 종료 코드 0, 설정 파일 186개 경로 가운데 값이 달라진 것은 0개다. 설치 직후와
  30초 뒤 모두 `cam-operate`·`ord` 는 inactive 이고 gstApp 은 없었다(1.0.0.9 와 같다). 재부팅 뒤 적재된 max9296 의
  srcversion 이 새 빌드 값이고, 돌던 gstApp 이 패키지 안 파일과 같았으며, 닫힌 녹화 파일 두 개가 `hevc` 였다.
- **제품 구성 측정**(같은 보드. 패키지의 gstApp 에 프레임 추적 옵션을 붙이는 래퍼와 재부팅 키 끄기를 측정 동안만
  쓰고 되돌렸다. 건너뛴 프레임은 앱 추적으로 포트별로 셌고, CPU 는 4코어 = 100% 로 61초씩 두 번 쟀다):
  - 4채널 1920×1080 30fps, H.265 1024 kbps, 240초: 건너뛴 프레임 0.042%·0.028%, 받은 율 29.81·29.82 fps. CPU 는
    보드 21.9%·22.1%, gstApp 6.9%·7.0%. 앱 시작 뒤 드라이버 경고 0건. 녹화 파일 네 개가 `hevc`(Main, 1920x1080, 30/1).
  - 4채널 640×360 120fps, H.265 1024 kbps, 120초: 건너뛴 프레임 0.056%·0.063%, 받은 율 두 포트 모두 119.06 fps.
    CPU 는 보드 30.3%·29.4%, gstApp 17.2%·16.6%. 녹화 파일 네 개가 `hevc`(Main, 640x360, 120/1). 커널 경고 1건
    (`max9296_configure_shared_fsync_locked peer mode=2560x720 fps=120 max_fps=60 over mode max`): 요청한 모드는
    모드 표 범위 안이고, 짝 링크의 모드가 2560x720 으로 읽힌 까닭은 확인하지 않았다.
  - 녹화 파일의 프레임 수는 설정 fps 대로 나오므로(60초에 1800·7200) 받은 프레임은 파일이 아니라 앱 추적으로 셌다.
  - 측정 뒤 원래 설정으로 되돌렸다. 시험 전 설정과 달라진 경로 0개, 다시 띄운 뒤 녹화 파일 두 개가 `hevc` 였다.

## 최신 변경사항 (2026-12-06) — 1.0.0.9 / 기본 코덱을 H.265 로 바꾼다 (이슈 #280)

- 전달 패키지를 `pim-mp 1.0.0.9`로 올렸다. `dpkg --compare-versions 1.0.0.9 gt 1.0.0.8`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.9` 줄을 더했다.
- **왜 바꾸나**: 1.0.0.8 까지 기준 설정(`edgeconf_pim_base.json`)에는 `VHL_CAM.enc` 가 없어서 gstApp 이 자기
  기본값인 H.264 로 인코딩했다. `.4` 에서 4채널 FHD 30fps·1024 kbps 를 240초씩 쟀을 때, 앱 추적으로 센 건너뛴
  프레임이 H.264 는 네 번 모두 5.0~6.0% 였고 H.265 는 한 번 재서 포트별 0.07%·0.10% 였다. CPU(4코어 = 100%)는
  H.264 가 보드 25.2~27.0%·gstApp 7.5~7.6%, H.265 가 보드 23.8~24.2%·gstApp 6.9~7.0% 였다. 720p 60fps 와
  640×360 120fps 는 두 코덱의 손실이 같은 수준(0.11~0.18%)이었다. 이 측정을 보고 기본 코덱을 H.265 로 정했다.
  - 위 측정 구성은 제품 패키지 그대로가 아니다. 시험용 dtb·외부 ISI 모듈·시험용 드라이버와 gstApp 을 쓴 구성이고,
    링크 속도만 제품과 같다.
  - 제품 구성에서도 쟀다. 시험 구성을 걷어내고 1.0.0.9 를 설치한 `.4`(내장 ISI 드라이버, 패키지의 max9296 드라이버와
    gstApp)에서 같은 4채널 FHD 30fps·1024 kbps 를 240초씩, 코덱을 번갈아 두 번씩 쟀다. 건너뛴 프레임은 H.265 가
    포트별 0.01~0.04%, H.264 가 3.89~4.42% 였다. CPU(4코어 = 100%, 61~62초씩 두 번)는 H.265 가 보드
    21.7~22.3%·gstApp 6.9~7.0%, H.264 가 보드 25.1~25.7%·gstApp 7.6% 였다. gstApp 은 패키지의 실행 파일에 프레임
    추적 옵션 두 개를 붙여 띄웠다.
  - H.264 에서 손실이 큰 원인은 확인하지 못했다.
- **바꾼 것**:
  - `edgeconf_pim_base.json`: `VHL_CAM.enc` 를 `"h265"` 로 더했고, 네 채널의 `profile` 을 `[9, 9]`(H.264
    Baseline)에서 `[0, 0]`(H.265 Main)으로 바꿨다.
  - `update_edgeconf.sh`: `enc` 가 없거나 문자열이 아니면(`null` 포함) `"h265"` 를 적는다. 채널의 `profile` 이
    없으면 그 설정의 코덱 기본값(`enc` 가 `"h265"` 면 `[0, 0]`, 아니면 `[9, 9]`)을 넣는다. 그 코덱의 범위
    (h264 9~12, h265 0~2) 밖 숫자는 원소 하나씩 같은 기본값으로 바꾼다. 0 이상의 범위 밖 정수라면 gstApp 이
    기동 때 오류 로그를 남기고 고르던 값과 같다. 배열이 아닌 `profile` 과 숫자가 아닌 원소는 건드리지 않는다.
- **업그레이드하면 달라지는 것**: `enc` 를 적지 않은 설정(1.0.0.8 까지의 기준 형식)은 설치 때 `"h265"` 가 적히고
  `profile` 이 `[0, 0]` 이 된다. `enc` 는 채널별로 나눌 수 없어서 녹화 파일과 RTSP 스트림이 함께 H.265 로 바뀐다.
  H.264 용으로 골라 둔 `profile`(예: `[11, 11]`)은 남지 않는다. `enc` 를 이미 적어 둔 설정은 그 값을 그대로 두고,
  그 코덱 범위 밖의 `profile` 숫자만 기본값으로 바꾼다.
- **H.264 로 계속 쓰려면**: 설정에 `"enc": "h264"` 를 적는다. 업그레이드 전에 적어 두면 `profile` 도 그대로 남는다.
  업그레이드 뒤에 적으면 `profile` 을 9~12 로 같이 고치거나 `update_edgeconf` 를 한 번 돌린다. 고치지 않으면
  gstApp 이 기동 때 채널마다 오류 로그를 남기고 Baseline(9)으로 동작한다.
- **런타임 설정 검사**: `enc` 는 기준 파일의 키가 되었으므로 다른 기준 파일 키와 같이 런타임 설정 검사에서
  필수이고 문자열이어야 한다(1.0.0.5 의 캡처 키 네 개와 같은 규칙. 값이 `"h264"`·`"h265"` 인지는 보지 않는다).
  `enc` 가 있는데 문자열이 아닌 설정(`null`·`false`·숫자)은 카메라 시작 때 `runtime.VHL_CAM.enc must be str` 로
  거부되어 카메라가 뜨지 않는다. 1.0.0.8 까지는 그런 값에서 gstApp 이 기본값 H.264 로 동작했다. 설치 때는
  `update_edgeconf` 가 그런 값을 `"h265"` 로 고치므로, 설치 뒤에 그런 파일을 넣었을 때만 해당한다.
- **설치 순서**: 설치하면 preinst 가 카메라 서비스를 멈추고, postinst 는 `update_edgeconf` 로 설정을 고친 뒤 카메라
  서비스를 시작하지 않는다. 카메라는 다음 시작(재부팅 포함) 때 새 설정으로 뜬다. 설치 전에 게시된 런타임 설정
  문서(`enc` 없음)를 새 검사기에 주면 `runtime.VHL_CAM.enc is required` 로 거부하는 것은 호스트에서 확인했다.
  `.4` 에서 카메라가 도는 중에 `dpkg -i` 로 설치했을 때, 설치 직후와 30초 뒤에 `cam-operate` 와 `ord` 는 inactive
  였고 gstApp 은 없었으며 `/run/pim-camera/config/edgeconf_pim.json` 도 없었다. 카메라는 재부팅한 뒤에 떴다.
- **설치 뒤에 예전 형식 설정을 넣었을 때**: 원격 설정 업로드나 백업 복원으로 `enc` 가 없는 파일을 넣으면 카메라
  시작 때 `enc` 만 기준값 `"h265"` 로 런타임 문서에 채워진다(`CONFIG_FILLED` 로그, 파일은 그대로). 이미 있는
  `profile` 은 시작 때 건드리지 않으므로, `[9, 9]` 가 남아 있으면 gstApp 이 채널마다 오류 로그를 남기고
  Main(0)으로 동작한다. `update_edgeconf` 를 돌리면 설정 파일이 정리된다.
- **바뀌지 않은 것**: gstApp 실행 파일과 gstApp 자체의 기본값(H.264). 런타임 문서에는 `enc` 가 늘 있으므로 그
  기본값은 `enc` 가 `"h264"`·`"h265"` 가 아닌 문자열일 때만 쓰인다. `gop`·`quant`·`qp_min`·`qp_max` 의 보충값과
  그 밖의 키도 그대로다.
- **함께 달라질 수 있는 것**: `rtsp_tune.frame_id_sei` 를 손으로 켜 둔 설정은, H.264 에서 gstApp 이 경고를 남기고
  끄던 이 기능이 H.265 에서는 켜진다. 기준 파일과 `update_edgeconf` 에는 이 키가 없다.
- **테스트**(호스트, jq 1.6 과 1.7.1):
  - `max9296_config_migration_test.py` 에 기본 코덱 검사를 더했다. `enc` 없는 1.0.0.8 형식 문서는 `"h265"` 와
    `[0, 0]` 이 되고 그 밖의 값은 그대로이며 두 번 돌려도 같다. 명시한 `"h265"`·`"h264"` 는 유지되고 범위 밖
    숫자만 원소별로 바뀐다. 알 수 없는 문자열은 그대로 두고 H.264 범위로 다룬다. 문자열이 아닌 `enc`
    (`null`·`false`·숫자·배열)는 `"h265"` 가 된다. 배열이 아닌 `profile` 과 숫자가 아닌 원소는 그대로 남고 나머지
    채널은 고쳐진다. 수정 전 코드에서 실패하고, 스크립트를 한 군데씩 바꾼 변이 여덟 가지(스크립트 미수정, `enc`
    보충 삭제, `enc` 보충을 없을 때만으로 되돌림, `enc` 를 늘 덮어씀, 범위 밖 교체 삭제, H.264 쪽 범위 해제, 원소의
    숫자 형식 검사 제거, `profile` 의 배열 형식 검사 제거)에서도 실패한다.
  - `runtime_config_test.py` 에 셋을 더했다. `enc` 없는 소스는 런타임 문서에 `"h265"` 가 채워지고 소스 파일은
    그대로다(수정 전 코드에서 실패). 문자열이 아닌 `enc` 는 시작 때 거부된다(수정 전 코드에서 실패). 명시한
    `"h264"` 는 유지된다(수정 전에도 통과하는 보존 검사).
  - 이전·새 `update_edgeconf` 를 같은 입력 세 가지에 돌려 비교했다. 1.0.0.8 기준 설정과 운영자가 고친 설정은
    `enc` 추가와 네 채널 `profile` 만 다르고, `enc` 를 `"h264"` 로 적은 설정은 차이가 없다. 두 jq 판의 결과
    파일은 바이트까지 같다.
- **보드 확인**(`.4`, bash 5.0.17·jq 1.6): 보드의 실제 설정 사본에서 `enc` 를 지우고 `profile` 을 `[9, 9]` 로 둔
  입력에, 설치된 1.0.0.8 스크립트와 새 스크립트를 돌렸다. 새 스크립트 결과만 `enc` 가 `"h265"`, 네 채널
  `profile` 이 `[0, 0]` 이고 두 결과의 차이는 그 다섯 경로뿐이다. 두 번 돌려도 같다.
- **설치 확인**(`.4`, 시험 구성을 걷어낸 상태): `enc` 를 지우고 `profile` 을 `[9, 9]` 로 둔 4채널 FHD 30fps 설정으로
  1.0.0.8 에서 띄우면 녹화 파일 네 개가 H.264(Constrained Baseline)였다. 그 상태에서 1.0.0.9 를 `dpkg -i` 로
  설치하자 설정 파일에서 달라진 것은 `enc` 추가와 네 채널 `profile` 의 다섯 경로뿐이었다. 재부팅 뒤 런타임 문서의
  `enc` 는 `"h265"`, 녹화 파일 네 개는 HEVC(Main)였고, 앱을 한 번 재시작(`gstapp_restart`)한 뒤에도 같았다. 코덱은
  닫힌 녹화 파일을 ffprobe 로 읽어 판정했다. 그 뒤 보드의 원래 설정(`"enc": "h265"` 를 적어 둔 2채널 15fps)에
  `update_edgeconf` 를 돌렸을 때 달라진 경로는 없었다. RTSP 스트림의 코덱은 받아 보지 않았다.
- **범위 밖**: 받는 쪽(RTSP 수신기, 녹화 파일을 읽는 프로그램)이 H.265 를 지원하는지는 확인하지 않았다.
  `edgeconf_cis_base.json`(모델 이름이 `pim-` 으로 시작하지 않을 때 `/etc/defaultconf.json` 의 원본)은 바꾸지
  않았다. 이 파일에는 `enc` 가 없고 `profile` 은 `[9, 9]` 다. `update_edgeconf` 는 모델을 가리지 않고 `enc` 와
  `profile` 을 고친다.

## 최신 변경사항 (2026-12-02) — 1.0.0.8 / 감시 데몬이 값을 읽으려고 띄우던 프로세스를 없앤다 (이슈 #274)

- 전달 패키지를 `pim-mp 1.0.0.8`로 올렸다. `dpkg --compare-versions 1.0.0.8 gt 1.0.0.7`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.8` 줄을 더했다.
- **무엇이 문제였나**: 감시 데몬(`chk_cam_operate.sh`)은 약 2.4초마다 한 바퀴 돈다. 바퀴마다 끊김 표시
  (`/tmp/bg_chk_flag.bin`), 드라이버 `link_status` 두 개, 시작 마커(`/tmp/start_video_time_chk`)를
  `cat | tr -d '\n'` 로 읽고, 지울 것이 없어도 `rm -f` 를 두 번 띄웠다. 평소 설정(FHD 15fps, ch1·ch3)의 `.4` 에서
  이 데몬과 그 자식 프로세스가 보드 CPU 의 3.7~4.0%(4코어 = 100%)를 썼다.
- **바꾼 것**(`chk_cam_operate.sh` 네 곳):
  - `read_driver_disconnect`, `get_cam_disconnect_flag`, 메인 루프의 시작 마커 읽기: 내장 `read -r -N 4096` 으로
    파일을 한 번에 읽고 개행을 지운다. 예전의 `cat | tr -d '\n'` 과 같은 문자열이 된다(NUL 바이트를 건너뛰는
    것까지 같다).
  - `maybe_init_cam_on_disconnect` 의 회복 분기: 끊김 상태 파일과 재부팅 플래그를, 그 파일(또는 끊어진 심볼릭
    링크)이 있을 때만 `rm -f` 한다.
- **바뀌지 않은 것**: 함수 이름과 값을 돌려주는 방식, 읽은 값으로 내리는 판정, 로그 줄, 복구 동작, 한 바퀴의
  대기(2초). 작업이 짧아져 주기만 약 2.4초에서 2.34초로 줄었다.
- **이 파일들에 들어가지 않는 입력에서 달라지는 것**: 4096자를 넘는 내용은 앞 4096자만 읽는다. 읽는 대상은
  sysfs 값과 텍스트 표시 파일이고 길이는 수십 바이트 이하다.
- **측정**(`.4`, 평소 설정, 120초씩, 4코어 = 100%, 데몬의 자기 시간 + 자식 누적 시간): 수정 전은 두 번 재서
  3.70%·4.03%, 수정 후는 3.45% 다(자식 누적 3.23%·3.53% → 2.97%). 평상시 한 바퀴의 자식 CPU 는 243·255 → 198ms.
  같은 때 60초로 잰 보드 전체는 12.3~12.6% → 11.8%, 초당 새로 생기는 프로세스는 85~86 → 80개다.
- **테스트**: `test/cam_link/monitor_read_fork_test.sh` 를 더했다. 스텁만 둔 `PATH` 에서 읽기 함수 둘과 시작 마커
  읽기를 돌려, 읽은 값(없는 파일·빈 파일·여러 줄·숫자가 아닌 값·NUL 바이트·폴더)과 외부 명령을 띄우지 않음을
  단언하고, 회복 분기가 지울 것이 있을 때만 `rm` 을 띄우는지 본다. 수정 전 코드에서는 단언 31개 가운데 15개가
  실패한다.
- **범위 밖**: 복구 라이브러리의 생존 확인·소유 상태 확인과, 매분 도는 유지보수 블록·파일 검사는 바꾸지 않았다.

## 최신 변경사항 (2026-12-01) — 1.0.0.7 / 점검 루프가 띄우는 짧은 프로세스를 줄인다 (이슈 #272)

- 전달 패키지를 `pim-mp 1.0.0.7`로 올렸다. `dpkg --compare-versions 1.0.0.7 gt 1.0.0.6`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.7` 줄을 더했다.
- **무엇이 문제였나**: 점검 루프(`BG_Check_for_pim.sh`)는 약 3초마다 한 바퀴 돌며 점검 스크립트 일곱 개를 새 셸로
  띄우고, 그 안에서 `date`·`basename`·`bc`·`cat`·`tr`·`lspci`·`pgrep` 같은 명령을 여럿 띄운다. 평소 설정(FHD 15fps,
  ch1·ch3)의 `.4` 에서 이 루프가 띄운 프로세스가 보드 CPU 의 7.4%(4코어 = 100%)를 썼고, 같은 때 gstApp 은 1.2% 였다.
- **바꾼 것**(외부 명령을 bash 내장 기능과 sysfs·procfs 읽기로):
  - `BG_Check_for_pim.sh`: gstApp 실행 확인을 매 바퀴 `pgrep -x` 로 하지 않고, 한 번 찾은 pid 의
    `/proc/<pid>/comm` 이 여전히 앱 이름인지 본다. 이름이 다르거나 pid 가 없으면 `pgrep` 으로 다시 찾는다.
    드라이버 끊김 값(`link_status`)은 내장 `read` 로 읽는다. `CLEAR_CHK_LOG` 는 지울 표시가 있을 때만 `rm` 을 한 번
    띄우고, `bg_chk_flag.bin` 은 없을 때만 만든다 — 이 파일의 수정 시각은 이제 한 바퀴에 한 번(플래그 값을 다시 쓸
    때)만 바뀐다.
  - `chk_wifi.sh`: `lspci | grep -o 'Marvell Technology'` 대신 `/sys/bus/pci/devices/*/vendor` 에서 제조사 ID
    `0x11ab`·`0x1b4b` 를 찾는다(보드의 `pci.ids` 에서 이름에 그 문자열이 든 제조사가 이 둘이다). `iw dev` 결과의
    인터페이스 이름 확인도 내장 비교로 한다. 일치가 두 번 이상이면 오류로 보는 것은 예전과 같다.
  - `chk_cam_connect.sh`: CTRL3 값 추출을 `grep -oE | head -1` 대신 `[[ =~ ]]` 로 하고, 정상 기록의 간격 확인에
    `$EPOCHSECONDS` 와 내장 `read` 를 쓴다.
  - `chk_cpu_temp.sh`: `bc` 대신 정수 산술을 쓴다.
  - `chk_voltage.sh`: 전압 도구 출력을 내장 기능으로 읽고, 소수 4자리까지의 값은 정수로 바꿔 문턱값(20.4, 27.6)과
    비교한다. 그 밖의 형태는 예전처럼 `bc` 로 비교한다.
  - `chk_sd_mount.sh`·`chk_eth1.sh`: 이름과 시각을 내장 기능으로 만들고, SD 쓰기 시험은 `touch` 대신 `: >>` 로 한다.
  - `lib/cam_state.sh`: `cam_state_touch` 가 `date +%s` 대신 `$EPOCHSECONDS` 를 쓴다.
  - 오류 표시에 적는 시각은 `date +"%Y-%m-%d %T,%3N"` 대신 `$EPOCHREALTIME` 과 `printf '%(...)T'` 로 만든다. 형식은 같다.
- **바뀌지 않은 것**: 무엇을 오류로 보는지, 오류 표시 파일의 이름과 내용 형식, 로그 줄, 점검 순서. 한 바퀴의 대기
  (`sleep 1` 과 LED 1초)도 그대로이고, 작업이 짧아져 주기만 약 2.8초에서 2.2초로 줄었다.
- **커널·도구가 내지 않는 형태에서 달라지는 것**: 온도 값이 정수가 아닌 글자면 예전에는 `bc` 가 0 으로 보아 정상이었고
  지금은 오류다. `link_status` 가 여러 줄이면 첫 줄만 본다.
- **측정**(`.4`, 평소 설정, 60초, 4코어 = 100%, 고친 전압 도구와 함께): 점검 루프가 띄운 프로세스의 CPU 7.4% → 1.8%,
  보드 전체 18.2% → 12.5%, 초당 새로 생기는 프로세스 107 → 87개. 한 바퀴의 구성 요소별 CPU 는 WiFi 점검 113.5 → 52.0ms,
  링크 점검 97.4 → 39.4ms, gstApp 확인 88.6 → 0.2ms, 온도 점검 27.4 → 5.5ms, 드라이버 값 읽기 15.9 → 0.1ms 다.
- **전압 점검과 전압 도구**: 전압 점검 한 번(424.9ms)의 대부분은 전압 도구 `/opt/pim/bin/mcp_trust_test`(이 저장소
  밖의 바이너리)가 실행 때마다 모델 이름을 알아내려고 부르는 `debconf-show pim-mp` 가 쓴다(도구 한 번 393.6ms).
  도구가 모델 이름을 `/etc/cts/model_info.json` 에서 읽게 고치면 도구 한 번이 5.7ms 가 되고, 이 패키지의 스크립트와
  합쳐 전압 점검이 12.7ms 가 된다. 위 측정은 그렇게 고친 도구를 올려 잰 값이다. 도구가 예전 것이면 이 패키지만으로는
  전압 점검이 397.4ms 로 남는다.
- **테스트**: `test/cam_link/check_loop_fork_test.sh` 를 더했다. 평상시 경로가 띄우는 외부 명령을 이름과 횟수까지
  단언하고(스텁만 둔 `PATH` 로 돌려 목록에 없는 명령도 드러낸다), 전압·온도의 경계값, PCI 제조사, gstApp 확인,
  오류 표시의 시각 형식을 본다. 수정 전 코드에서는 실패한다. CI 의 의존 도구 확인에 `bc` 를 더했다.
- **범위 밖**: 감시 본체(`chk_cam_operate.sh`, 같은 측정에서 3.4%)와 오류가 이어질 때만 도는 경로
  (`MAKE_RESULT_FLAG` 의 `bc`, `streak_get` 의 `cat | tr`)는 바꾸지 않았다.

## 최신 변경사항 (2026-12-01) — 1.0.0.6 / edgeconf 에 없는 카메라 키를 시작 때 기준값으로 채우고 거부 사유를 로그에 남긴다 (이슈 #270)

- 전달 패키지를 `pim-mp 1.0.0.6`으로 올렸다. `dpkg --compare-versions 1.0.0.6 gt 1.0.0.5`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.6` 줄을 더했고, `1.0.0.5` 줄의 gstApp 표기에서 커밋 해시를 뺐다.
- **없는 키를 시작 때 채운다**: 카메라 서비스가 시작하거나 `apply-config` 를 할 때, 고른 edgeconf 의 `VHL_CAM` 에서
  이미 있는 객체 안의 낱개 키(값이 객체가 아닌 키)가 없으면 기준 파일(`edgeconf_pim_base.json`) 값으로 채워 런타임
  설정 문서를 만든다. edgeconf 파일은 바꾸지 않는다. 이미 있는 값은 명시한 `false`·`0` 을 포함해 그대로 둔다.
  `NETWORK.ETH1`, `ORD`, `VCM` 은 채우지 않는다. 1.0.0.5 까지는 키가 하나라도 없으면 카메라 서비스가 시작하지
  못했다.
- **채우지 않고 거부하는 것**: 객체(구획 `i2c1`·`i2c2`, 채널 `chN`, `capture`, `queue_tune` 등)가 통째로 없으면
  만들지 않는다. 그런 파일은 값을 옛 위치에서 옮겨 와야 하는 예전 형식이고, 그 일은 `update_edgeconf` 가 한다.
  `VHL_CAM` 최상위의 `vhl_name`, `line`, `floor`, `cam_width`, `cam_height`, `recording_time`,
  `event_auto_remove`, `event_storage_size` 여덟 키도 없으면 채우지 않는다. `update_edgeconf` 도 만들지 않는
  키이고, 두 목록이 같은지는 테스트가 본다. 이때는 시작하지 않고 다음 사유를 남긴다:
  `edgeconf is missing VHL_CAM keys that start does not fill (<경로,…>); run update_edgeconf to migrate an older file, and set site keys by hand: <파일>`.
  값의 형식이 기준과 다른 설정(예: `VHL_CAM.capture` 가 불리언)은 전과 같이 거부한다.
- **로그**: 키를 채웠으면 `local0.notice` 로
  `[CAM][cam_operate_control] CONFIG_FILLED: <개수> source key(s) missing, filled from base defaults: <경로,…>`
  한 줄을 남긴다(경로 목록은 300자에서 자른다). 설정이 거부돼 시작하지 못하면 `local0.err` 로
  `[CAM][cam_operate_control] CONFIG_INVALID: <사유>` 를 남긴다(사유는 300자에서 자른다). 예:
  `CONFIG_INVALID: runtime.VHL_CAM.capture must be an object`. 1.0.0.5 까지는 사유가 어디에도 남지 않았다.
- **바뀌지 않은 것**: 이미 게시된 런타임 설정 문서를 읽는 쪽의 검사는 키가 없으면 거부하는 그대로다.
  `update_edgeconf` 와 설치 절차는 바뀌지 않았다.
- **`update_edgeconf` 와의 대조**(호스트): 1.0.0.4 형식 기준 설정(빠진 키 4개)과 0.6.3.3 형식 기준 설정(36개), 그리고
  개발 중 보드에서 받아 둔 설정 파일을 합쳐 8건(빠진 키 4~36개)에서, 채운 런타임 설정과 `update_edgeconf` 를 돌린
  뒤의 런타임 설정이 기준 파일의 키에서 모두 같았다. 다른 것은 기준 파일에 없는 채널별 `awb` 하나다. 이 키는
  `update_edgeconf` 만 더하고, 없으면 gstApp 이 내장 기본값을 쓴다. `update_edgeconf` 를 거친 설정 10건은 수정
  전과 런타임 설정 후보가 바이트 단위로 같고 로그 줄도 생기지 않았다. `queue_tune` 과 채널별 `led_flash` 객체가
  없는 옛 예제 설정 1건은 위 사유로 거부된다.
- **예전 형식의 예**: 채널 설정을 `VHL_CAM.ch0`~`ch3` 이나 `cam_ch0`~`cam_ch3` 에 두던 2024-03 의 두 형식은
  `queue_tune`, `capture`, `rtsp_tune`, `i2c2`, `i2c1` 이 없어 위 사유로 거부된다. 같은 파일에 `update_edgeconf` 를
  돌리면 옛 값이 새 구획으로 옮겨져(꺼 둔 채널은 꺼진 채로) 검사를 통과한다(호스트 확인).
- **gstApp 바이너리**: 소스는 1.0.0.5 와 같은 커밋(`1a07588`)이고 빌드 폴더만 바꿔 다시 빌드했다. ELF 36개 구역
  가운데 `.text`·`.rodata`·`.data` 를 포함한 31개는 1.0.0.5 바이너리와 같고, 빌드 식별자·디버그 정보·심볼 표
  다섯 구역(`.note.gnu.build-id`, `.debug_info`, `.debug_str`, `.symtab`, `.strtab`)만 다르다. sha256
  `1cad4314fdb6…`, 2,223,728 바이트.
- **1.0.0.5 절의 정정 두 곳**: 예전 형식 설정으로 시작하지 못한 부팅의 `local0.log` 서술(아래 절에 고쳐 적었다)과,
  `VHL_CAM.capture` 가 불리언인 형식을 0.6.3.3 형식이라고 부른 표기다. 0.6.3.3 의 기준 설정은 `capture` 가
  객체이고, 불리언은 그보다 앞선 형식이다.

## 최신 변경사항 (2026-11-30) — 1.0.0.5 / edgeconf 에 캡처 색차·G2D 잘라내기·직접 압축 키를 더하고 gstApp 을 올린다 (이슈 #268)

- 전달 패키지를 `pim-mp 1.0.0.5`로 올렸다. `dpkg --compare-versions 1.0.0.5 gt 1.0.0.4`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.5` 줄을 더했다.
- **edgeconf 의 새 키 네 개**: 기본값에서는 캡처 사진이 1.0.0.4 와 같이 4:4:4 로 저장된다. 값을 바꾸려면 운영자가
  장비의 edgeconf 를 직접 고친다.
  - `VHL_CAM.capture.subsampling`: 정수. 기본 `444`. `444`, `422`, `420` 중에서 turbo 캡처의 JPEG 색차
    서브샘플링을 고른다.
  - `VHL_CAM.capture.g2d_crop`: 불리언. 기본 `true`. 두 채널이 한 쌍으로 오는 구성에서 캡처 채널의 잘라내기를
    CPU 복사 대신 G2D 가 한다.
  - `VHL_CAM.g2d_crop`: 불리언. 기본 `true`. 녹화·스트리밍 인코더 경로에서 같은 일을 한다.
  - `VHL_CAM.capture.direct_yuv`: 불리언. 기본 `false`. turbo 캡처가 카메라 YUV 를 RGB 변환 없이 압축한다. 켜면
    `444` 요청은 4:2:2 로 저장되고 사진의 명암이 전과 다르다.
- **기본 파일과 업그레이드**: 네 키를 `edgeconf_pim_base.json` 에 넣었고, `update_edgeconf`가 없는 키만 기본값으로
  더한다. 이미 있는 값은 명시한 `false` 를 포함해 덮어쓰지 않는다. 새로 설치한 보드, 1.0.0.4 에서 올린 보드,
  `VHL_CAM.capture` 가 불리언인 예전 형식 설정에서 올린 보드 모두 같은 기본값을 받는다.
- **런타임 설정 검사**: 네 키는 기본 파일의 키이므로 다른 기본 파일 키와 같이 런타임 설정 검사에서 필수다.
  불리언 키는 `true`/`false` 여야 하고 `subsampling` 은 정수여야 한다. `subsampling` 이 444/422/420 이 아닌
  정수이면 검사는 통과하고, gstApp 이 경고를 남기고 444 로 쓴다.
- **설정 파일을 통째로 바꿔 넣을 때**: 네 키가 없는 설정 파일(1.0.0.5 보다 앞선 형식)은 런타임 설정 검사가
  `runtime.VHL_CAM.g2d_crop is required` 로 거부한다. 그 파일이 `/root/shared_v` 에 있는 채로 다음에 시작하면
  카메라 서비스가 시작하지 못한다. 개발 보드에서는 `cam-operate` 가 `activating` 에 머물고 런타임 설정 문서와
  gstApp 이 없었으며, `local0.log` 에는 `camera startup transaction failed rc=64` 줄과 1분마다의
  `RUNTIME_UNAVAILABLE` 줄이 남고 거부 사유는 남지 않았다(1.0.0.6 에서 이 동작이 바뀌었다. 위 절). 빠진 키를
  채우는 `update_edgeconf` 는 패키지 설치(postinst, `install_deb.sh`)와 공장 초기화 스크립트에서만 돈다. 그래서
  설치 뒤에 원격 설정 업로드(vsd `UPLOAD_CONFIG`)나 백업 복원으로 예전 형식 파일을 넣었으면 `update_edgeconf` 를
  실행하고 재부팅한다. 개발 보드에서 1.0.0.4 형식 설정으로 이 절차를 밟아 정상 기동과, 설정이 업그레이드 직후와
  같아지는 것을 확인했다. 0.6.3.3 형식의 기준 설정도 `update_edgeconf` 뒤에 검사를 통과한다. 없는 키를
  기본값으로 넘기지 않는 것은 1.0.0.4 와 같은 동작이다(0.6.3.3 형식 설정은 1.0.0.4 에서도
  `runtime.VHL_CAM.i2c2.crop_enable is required` 로 거부된다).
- **동작 변화**: 기본값에서 캡처 사진은 4:4:4 를 유지한다. 다만 채널 잘라내기가 캡처 경로와 녹화 경로 모두에서 이제
  G2D 로 이루어진다(CPU 사용이 줄어든다). 두 `g2d_crop` 키를 `false` 로 하면 이전 경로로 돌아간다.
- **gstApp `973b1d7` → `1a07588`**: 한 쌍에서 한 채널만 켠 상태로 turbo 캡처를 요청하면 응용이 SIGSEGV 로 죽던
  결함을 고쳤다. 그 밖의 변경은 다음과 같다.
  - 캡처 색차 서브샘플링 키(PR #154)와 기본값 4:4:4 복원(PR #162).
  - 캡처 채널 G2D 잘라내기(PR #159), 인코더 경로 G2D 잘라내기(PR #161).
  - 직접 YUV 압축 옵션(PR #163).
- **측정**(개발 보드 한 대, 응용만 따로 띄운 상태. 수치는 gstApp 의 `docs/CAPTURE_OPTIMIZATIONS.md` 에서 옮겼다):
  - 녹화 1080p 15 fps, 네 채널, HEVC(7절): `VHL_CAM.g2d_crop` 을 `false` 로 했을 때 gstApp CPU 82.2%(코어 하나가
    100%), `true` 로 했을 때 16.7%.
  - 캡처 색차(5절), 1920x1080 15 fps 한 채널당, 2채널: gstApp CPU 4:4:4 196%, 4:2:2 159%, 4:2:0 138%.
    네 채널은 4:4:4 378%, 4:2:2 304%, 4:2:0 263%.
  - 직접 YUV(8절), 캡처만, 1920x1080 10 fps 네 채널: `subsampling` 420 에서 `direct_yuv` `false` 157.9%·157.3%,
    `true` 142.8%·142.9%(각 두 번 측정). 444 요청에서 `false` 245.5%(4:4:4 로 저장), `true` 175.6%(4:2:2 로 저장).
- gstApp 이외의 `max9296.ko`(`172a76a`), `hantro_vc8000e_ext.ko`(`c37edf1`), GStreamer 교체본은 1.0.0.4 와
  같다. ord·vcm·vsd의 소스도 바뀌지 않았다.

## 최신 변경사항 (2026-11-26) — 1.0.0.4 / 채널 오류 표시가 링크 복구 뒤에 지워진다 (이슈 #192 후속)

- 전달 패키지를 `pim-mp 1.0.0.4`로 올렸다. `dpkg --compare-versions 1.0.0.4 gt 1.0.0.3`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.4` 줄을 더했다.
- **채널 오류 표시**: `/tmp/cam_state/channels/chN_error`가 `BG_Check_for_pim.sh`의 점검 주기마다 그 주기의
  링크 검사 결과를 따른다. 그 주기에 채널의 링크 오류가 있으면 `true`, 없으면 `false`다. 전에는 링크 오류 때
  `true`로 쓰기만 하고 지우지 않아, 링크가 복구된 뒤에도 `/tmp/cam_state`가 다시 만들어질 때(재부팅)까지
  `true`로 남았다. 상위로 보고하는 `bg_chk_flag`의 카메라 비트와 같은 기준이 됐다.
  - 링크 검사를 건너뛰는 주기(gstApp 이 재생 중이 아닐 때, 드라이버가 초기화되지 않은 버스)에는 `false`가 된다.
    `state`와 `streak`도 같은 주기에 `healthy`와 0 으로 돌아간다.
  - 감시와 복구 동작은 바뀌지 않는다. 패키지 안에서 이 표시를 읽는 함수는 `lib/cam_state.sh`의
    `cam_has_channel_error`뿐이고, 그 함수는 패키지 안에 호출부가 없다.
- gstApp(`973b1d7`), `max9296.ko`(`172a76a`), `hantro_vc8000e_ext.ko`(`c37edf1`), GStreamer 교체본은 1.0.0.3 과
  같다. ord·vcm·vsd의 소스도 바뀌지 않았다.

## 최신 변경사항 (2026-11-25) — 1.0.0.3 / 감시 사다리가 재부팅 전에 카메라 하드 리셋을 한다 (이슈 #192, PR #258~#265)

- 전달 패키지를 `pim-mp 1.0.0.3`으로 올렸다. `dpkg --compare-versions 1.0.0.3 gt 1.0.0.2`는 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.3` 줄을 더했다.
- **감시 사다리의 하드 리셋 단계**(#192, PR #259·#262·#263): `chk_cam_operate.sh`의 파일 검사, 시작 마커, 최종
  경로 정체 사다리가 `reboot_fallback`을 요청하기 전에 `camera_hard_reset`을 한 번 요청한다. 세 사다리의 단계표가
  같아졌다. 숫자는 사다리가 세는 실패 횟수다.

  | 사다리 | 1.0.0.2 | 1.0.0.3 |
  |---|---|---|
  | 파일 검사 | 1~3 `gstapp_restart`, 4~5 `module_reload`, 6부터 포기 | 1~2 `gstapp_restart`, 3 `module_reload`, 4 `camera_hard_reset`, 5부터 포기 |
  | 시작 마커 | 1~2 `gstapp_restart`, 3~4 `module_reload`, 5부터 포기 | 위와 같다 |
  | 최종 경로 정체 | 1~2 `gstapp_restart`, 3~4 `module_reload`, 5부터 포기 | 위와 같다 |

  - "포기"는 `file_check_reboot`가 켜져 있으면(기본) `reboot_fallback` 요청이고, 꺼져 있으면 횟수를 되돌리는 것이다.
  - 기본 설정의 동작이 바뀐다. 파일 검사만 이어서 실패하면 6번째가 아니라 5번째 실패에서 재부팅을 요청한다.
  - prepare 실패로 채널이 빠진 채 뜬 앱은 재시작 단계를 건너뛴다. 횟수가 2 이하면 3으로 올린다(전에는 3 이하면 4).
  - 파일 검사와 시작 마커 사다리는 횟수를 드라이버 모듈 미로딩 사다리와 함께 쓴다. 그 실패가 섞여 하드 리셋
    자리를 건너뛴 채 한계를 넘으면, 포기하기 전에 하드 리셋을 한 번 낸다.
  - 드라이버 모듈 미로딩 사다리와 장기 disconnect의 재부팅은 바꾸지 않았다. 경로별 적용과 그 이유는
    `docs/file_check_reboot-behavior.md` 2.7 절에 적었다(PR #265).
- **`file_check_reboot`를 끈 설정**(PR #259·#260·#261). 켜진 기본 설정에는 아래 세 가지가 적용되지 않는다.
  - 감시 데몬이 낸 복구 요청(출처 `monitor`, `liveness`)은 실패해도 실행기가 재부팅으로 올리지 않는다. 요청은
    `FAILED`로 끝나고 lifecycle은 `DEGRADED`가 된다. 그 밖의 출처(예: `operator`)는 전처럼 재부팅까지 간다.
  - 사다리가 한계를 넘어 횟수를 되돌리면 `disconnect_init_interval_sec`(기본 180초) 동안 쉰다. 전에는 쉬지 않고
    사다리를 되풀이했다. 쉬는 동안 생긴 실패는 쉰 뒤에 다룬다.
  - 실패한 복구 요청 때문에 `DEGRADED`가 됐으면 같은 간격마다 데몬이 `camera_hard_reset`을 한 번 요청한다. 전에는
    운영자가 조치할 때까지 멈춰 있었다.
- **복구 요청 직전의 ISP 근거 로그**(PR #264): 세 사다리가 실패를 판정해 단계를 고르기 직전에 드라이버의
  `health_raw`를 1초 간격으로 두 번 읽어, 채널별 ISP 프레임 카운터가 나아갔는지를 감시 로그에 한 줄로 남긴다
  (`isp evidence before <사유> request: ch0=ok(…) ch1=ok(…) | ch2=STALL(…) ch3=ok(…)`). `<사유>`는 사다리의
  실패 사유로, `file check failure`, `gstapp start marker missing`, `final path stall` 가운데 하나다. 기록
  전용이라 요청의 종류와 횟수는 그대로이고, 요청이 약 1.5초 늦게 나간다. 사다리가 실패를 판정하지 않는
  동안에는 남지 않는다. `file_check_reboot`를 끈 설정에서 횟수를 되돌리는 단계(요청 없음)에서도 남는다.
- **복구 CLI**(PR #258): `cam-recoveryctl request`와 `apply-config`에서 `--source`와 `--reason`을 생략할 수 있다.
  생략하면 출처는 `operator`, 사유는 `manual <정규 동작명>`이다. 값이 빠진 옵션(다음 인자가 `-`로 시작)은
  거절하고, `-`로 시작하는 값은 `--source=값`, `--reason=값`으로 준다.
- **패키지 구성**(PR #256): `/opt/pim/bin/test`에 개발 테스트 전체를 싣지 않고, runbook이 가리키는
  `test_final_stall_scenarios.md` 하나만 싣는다.
- **패키지에 실리는 문서**: `pim-guardian-runbook.md`와 `test_final_stall_scenarios.md`의 사다리 단계를 새 표에
  맞췄다. `camera-startup-timing.md`와 `V4L2_CTRL_GUIDE.md`는 내부 식별자를 일반 설명으로 바꿨다(PR #255·#258).
- gstApp(`973b1d7`), `max9296.ko`(`172a76a`), `hantro_vc8000e_ext.ko`(`c37edf1`), GStreamer 교체본은 1.0.0.2 와
  같다. ord·vcm·vsd의 소스도 바뀌지 않았다.

## 최신 변경사항 (2026-11-15) — 1.0.0.2 / vfat SD 에서 SD 쓰기 차단이 풀린다 (이슈 #251·#252, PR #253)

- 전달 패키지를 `pim-mp 1.0.0.2`로 올렸다. `dpkg --compare-versions 1.0.0.2 gt 1.0.0.1`은 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.2` 줄을 더했다.
- **vfat SD 쓰기 차단 해제**(#251): `chk_cam_operate.sh`는 SD 사용률이 98% 이상이거나 SD가 읽기 전용이 되면
  `/tmp/sd_write_disabled`를 만들고 녹화를 RAM으로만 보낸다. 사용률과 inode 사용률이 95% 아래로 내려오면 이
  파일을 지운다. 그런데 vfat은 inode를 세지 않아 `df -Pi`의 사용률 칸이 `-`이고, 숫자 비교가
  `[: -: integer expression expected`로 실패해 해제 조건이 늘 거짓이었다. 그래서 vfat SD에서는 한 번 걸린
  차단이 재부팅 전까지 풀리지 않았다. 개발 보드(vfat, 사용률 90%)에서 차단 파일을 만들자 3분 동안 지워지지
  않았고 녹화 파일 15개가 RAM에 쌓였다.
  - inode 사용률이 숫자가 아니면 빈 값으로 다뤄 inode 조건을 건너뛴다. inode를 세는 파일시스템의 동작은 같다.
  - SD에 쓸 수 없어 retention이 차단을 건 주기에는 해제 판정을 하지 않는다. 전에는 같은 주기에 사용률만 보고
    그 차단을 바로 지웠다(inode를 세는 파일시스템에서도 같았다).
  - 새 시험 `test/camera_health/sd_write_disable_flag_test.sh`가 vfat과 inode를 세는 출력 두 경우를 본다.
- **복구 사다리 문서**(#252, PR #253): 운영 문서 6개가 사다리 단계를 옛 스크립트 이름(`kill_test.sh`,
  `init_cam.sh`)으로 적던 것을 요청 이름(`gstapp_restart`, `module_reload`, `reboot_fallback`)과 코드의
  임계값으로 맞췄다. 패키지에 실리는 `pim-guardian-runbook.md`도 바뀌었다.
- gstApp(`973b1d7`), `max9296.ko`(`172a76a`), `hantro_vc8000e_ext.ko`(`c37edf1`), GStreamer 교체본은 1.0.0.1 과
  같다.

## 최신 변경사항 (2026-11-15) — 1.0.0.1 / 최종 경로 정체 감시가 실제로 판정한다 (이슈 #247·#249, PR #248)

- 전달 패키지를 `pim-mp 1.0.0.1`로 올렸다. `dpkg --compare-versions 1.0.0.1 gt 1.0.0.0`은 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.1` 줄을 더했다.
- **최종 경로 정체 감시 수정**(#247, PR #248): `chk_cam_operate.sh`의 `CheckFinalArrival`은 워밍업을
  `timer`로 쟀는데, `timer`는 조각이 열릴 때마다 0으로 돌아가 워밍업 기준을 넘지 못했다. 그래서 감시가 늘
  `WARMUP`만 썼고, 조각은 생기는데 최종 경로로 못 가는 정체에서 복구 요청이 나오지 않았다. 개발 보드에서
  `.all_done`을 330초 지우자 6개 세션 30개 파일이 RAM에서 지워졌고 복구 요청은 0건이었다.
  - 워밍업을 지금 떠 있는 gstApp 인스턴스가 조각을 연 것을 데몬이 본 시각부터 잰다. 신호는 gstApp만 쓰는
    세션 파일(`/tmp/start_video_session_chk`)이다. 분 경계 시작 마커는 vcm도 쓰므로 쓰지 않는다.
  - 경과 시간은 `/proc/uptime`으로 재고, 도착은 `/tmp/cam_last_final_ts`의 내용이 바뀐 것으로 알아본다.
  - 도착이 없다고 보는 시간은 `rec_min×2`분에 `file_check_delay + startup_grace_extra_sec`를 더한
    값이다(기본 140초).
  - 판정은 한 번에 한 단계다. 판정 뒤 감시를 풀고, 판정 직전에 앱 pid를 다시 본다. 거절된 요청은 단계로 세지
    않는다. 복구를 기다리는 동안 상태는 `STALL`을 유지한다. 사다리의 단계와 임계(1~2 `gstapp_restart`,
    3~4 `module_reload`, 5 이상 `reboot_fallback`)는 그대로다.
  - 개발 보드에서 스크립트만 바꿔 같은 정체를 주입했을 때, 마지막 도착 약 3분 뒤 `FINAL STALL ...
    (stall_cnt=1)`과 `gstapp_restart` 요청이 나왔고 주입이 끝난 뒤 `OK`로 돌아왔다. `module_reload`와
    `reboot_fallback` 단계는 자동 시험(`test/camera_health/final_stall_watch_test.sh`)으로만 확인했다.
  - 세션 파일을 쓰지 않는 앱 구성에서는 감시가 걸리지 않는다.
- gstApp(`973b1d7`), `max9296.ko`(`172a76a`), `hantro_vc8000e_ext.ko`(`c37edf1`), GStreamer 교체본은 1.0.0.0 과
  같다.

## 최신 변경사항 (2026-11-13) — 1.0.0.0 / 릴리스 버전을 올리고 기본 해상도를 되돌린다 (이슈 #238·#241, PR #239)

- 전달 패키지를 `pim-mp 1.0.0.0`으로 올렸다. camera19 의 `0.6.3.2+jhw.camera19`는 dpkg 비교에서 사내 배포본
  `0.6.3.3`보다 낮아, `0.6.3.3`이 설치된 보드에서 다운그레이드로 취급됐다.
  `dpkg --compare-versions 1.0.0.0 gt 0.6.3.3`은 참이다.
- `DEBIAN/control` 설명의 변경 이력에 `1.0.0.0` 줄을 더했다.
- **기본 해상도 복원**(#238, PR #239): 새 설치와 공장 초기화에 쓰는 `edgeconf_pim_base.json`의
  `VHL_CAM.cam_width`, `cam_height`, `fps`를 1280, 720, 15로 되돌렸다. `ad91145`가 640, 360, 30으로 바꾼 것은
  의도한 변경이 아니었다. 360p는 `max9296_640x360_fragment.json`을 병합해 쓴다. `update_edgeconf.sh`는 기존
  설정 파일의 이 세 값을 바꾸지 않는다.
- camera19 뒤에 들어온 다른 패키지 변경:
  - ord 가 패키지 버전을 `dpkg -s pim-mp`로 읽는다(GitLab ord `87976ac` 반영, PR #227).
  - pimwebserver 설치 단계를 `upgrade_file/setup.sh`로 옮겼다(GitLab `78b11cc`와 같게, `331a96e`).
  - `control` 변경 이력에 `0.6.3.3` 줄을 더했다(`cddd704`).
- gstApp(`973b1d7`), `max9296.ko`(`172a76a`), `hantro_vc8000e_ext.ko`(`c37edf1`), GStreamer 교체본은 camera19 와
  같다.

## 최신 변경사항 (2026-10-24) — camera19 / 한 CSI 기동 실패 때 나머지로 녹화하고 module_reload 로 복구 (gstApp #141·#145, 이슈 #223, PR #224)

- 전달 패키지를 `pim-mp 0.6.3.2+jhw.camera19`로 올렸다.
- **gstApp `973b1d7`**(이전 `bfb3af7`):
  - **한 CSI 기동 실패**(gstApp #145, PR #147): 한 CSI 의 MAX9296 prepare 쓰기가 거부되면 그 CSI 의 채널만 끄고
    다른 CSI 로 녹화한다. 예전에는 gstApp 이 종료해서 정상 CSI 도 함께 멈췄다.
  - health 스냅샷(`/run/pim-camera/gstApp.json`)이 끈 채널의 두 경우를 구분한다.
    - 기동 중 끈 채널은 `N/A`/`DISABLED` 에 evidence `configured=true` 와 `reason_detail` 로 낸다.
      예: `MAX9296 prepare failed (errno=-5)`.
    - 설정상 끈 채널은 `configured=false` 그대로다.
  - prepare 를 마친 CSI 의 파이프라인 구성이 실패하면, 그 CSI 의 prepare lease 를 60초 타임아웃에 맡기지 않고
    바로 취소한다.
  - 기동 중 상태 전환이 실패해도 이미 해제된 파이프라인을 쓰지 않는다(gstApp #141).
- **기동 일부 실패 뒤 파일검사 사다리**(#223, PR #224):
  - 문제: cold init 에 실패한 CSI 는 같은 MAX9296 전원 epoch 에서 다시 초기화할 수 없다. 그래서 `gstapp_restart`
    로는 돌아오지 않는다.
  - 고친 점: 지금 떠 있는 gstApp 의 스냅샷(`schema` 1, 같은 pid)에 그런 CSI 가 있고 빠진 채널이 그 채널이면,
    사다리가 `gstapp_restart` 를 건너뛰고 바로 `module_reload` 를 요청한다. module_reload 와 재부팅 상한은 그대로다.
    camera health 계약에는 이 소비를 유일한 예외로 적었다.
  - .6 측정: camera18 패키지에 이 gstApp 바이너리와 #223 스크립트(`schema` 검사를 넣기 전인 `9421d83` 판)를 얹어
    cold start 를 15회 했다. 기동 일부 실패
    2건이 각각 module_reload 1회로 38.4초·71.6초 만에 돌아왔다. 변경 전 사례는 약 142초, gstApp 재시작 4회였다.
- gstApp 바이너리는 `973b1d7` clean 빌드다. 2026-10-24 .6 검증에 쓴 `fb4d3e8` 빌드와 바이트 단위로 같다
  (md5 `7b665488…`). 둘 사이의 커밋 `0ce22c1` 은 시험만 바꾼다.
- imx-gst(`libgstmultifile.so` `ed36938`, `libgstrtspserver` `5ea8b13`)·imx-vpu(`libgstvpu.so` `d61eaf9`, `libfslvpuwrap`
  `1f55ed4`)·imx-hantro(`c37edf1`)·`max9296.ko`(`172a76a`)는 camera18 과 같다.
  - 2026-10-24 원격 master 헤드는 imx-gst `ed36938`, imx-vpu `d61eaf9`, imx-hantro `c37edf1` 이다.
  - max9296 `43b14c3` 은 `172a76a` 와 소스 차이가 없다.
- 알려진 문제: 냉각이 없는 보드에서는 AP1302 cold start 가 자주 실패한다(max9296 #118). 이번 릴리스는 그때
  정상 CSI 로 녹화를 이어 가고 복구를 앞당길 뿐, 실패 자체를 없애지는 않는다.
- 설치 뒤 재부팅한다(camera16 과 같다).

## 최신 변경사항 (2026-10-21) — camera18 / module_reload 직후 재지 않은 끊김 플래그 0 (이슈 #216, PR #220)

- 전달 패키지를 `pim-mp 0.6.3.2+jhw.camera18`로 올렸다. dpkg 는 이제 회사 패키지보다 높게 본다
  (`0.6.3+jhw.camera17` < `0.6.3.1` < `0.6.3.2` < `0.6.3.2+jhw.camera18`).
- **module_reload 직후 끊김 이력**(#216 C1, PR #220):
  - 문제: 복구 조치는 cam-operate 루프 안에서 돌고, 끝나면 chk 가 곧바로 BG 플래그를 읽는다. 이때 BG 는
    아직 링크를 재지 않았다. 시작 마커나 앱이 없거나, 활성 버스가 모두 link_status -1 이기 때문이다. chk 는
    그 0 을 회복으로 보고 끊김 상태 파일과 재부팅 플래그를 지웠다. 그래서 끊김이 이어지면 module_reload 가
    180초가 아니라 약 60초마다 돌았고, `DISCONNECT_MAX_SEC` 도 쌓이지 않았다.
  - 고친 점: 재지 않은 0 이면 이력과 플래그를 그대로 두고 상태에 `,kept` 표시를 붙인다. 보존 중인 이력은
    열린 episode 가 아니므로 시작 마커 사다리의 선택은 예전과 같다. 보존 중에 앱이 사라지면 #213 보류도
    붙여, 재지 않은 부재 시간은 세지 않는다.
  - 알려진 한계: 마커가 막 생긴 뒤 BG 가 다음 플래그를 쓰기 전에 chk 가 표본을 찍으면, 묵은 0 으로 지울 수
    있다. 실제 케이블 끊김은 STREAMON 뒤 드라이버가 알리므로 해당하지 않는다.
- C5(#216)는 지금대로 둔다. camera17 .6 에서 조치 뒤 시작 마커까지 걸린 시간을 쟀다. gstapp_restart 는
  5~6초, module_reload 는 18초였다(표본 5개, no start marker 0건). 둘 다 rst_time 25/35초 안이다.
- gstApp(`bfb3af7`)·imx-gst(`libgstmultifile.so` `ed36938`, `libgstrtspserver` `5ea8b13`)·imx-vpu(`libgstvpu.so`
  `d61eaf9`, `libfslvpuwrap` `1f55ed4`)·imx-hantro(`c37edf1`)·`max9296.ko`(`172a76a`)는 camera17 과 같다. 각 저장소의
  `git ls-remote` 헤드(2026-10-21)가 camera17 때 확인한 커밋과 같다.
- 설치 뒤 재부팅한다(camera16 과 같다).

## 최신 변경사항 (2026-10-21) — camera17 / gstApp 정지 대기·끊긴 재시작 뒤 복구·재생 뒤 liveness·죽은 기동 유예 제거 (이슈 #210·#193·#213·#214, PR #211·#212·#215·#217)

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera17`로 올렸다.
- **gstApp 정지 대기**(#210, PR #211): gstApp 종류(kind `app`·`gstapp`)의 기본 정지 대기를 5초에서 10초로
  늘렸다. gstApp 은 SIGTERM 뒤 EOS 를 최대 3초, NULL 전환을 최대 3초 기다려, 종료가 늦으면 마지막 조각을
  마무리하는 중에 SIGKILL 로 죽었다. .6 에서 SIGTERM 7초 뒤까지 gstApp 을 붙잡아 두면 camera16 은 5.86초에
  죽였고, 수정본은 8.25·8.18초에 정상 종료했다. gstApp 이 SIGTERM 에 끝내 응답하지 않으면 `gstapp_restart`
  (20.99→26.43초)와 `module_reload`(26.45→31.88초)가 약 5.4초 길어진다.
- **끊긴 재시작 뒤 복구**(#193, PR #212): `gstapp_restart` 도중 재부팅으로 "액션 SUCCEEDED + 요청 FAILED
  rc 70 interrupted" 기록이 남아도 liveness 가 rc 70 으로 멈추지 않는다. `gstapp_restart` 성공 검증이 ord·vcm
  을 요구하지 않아, 사다리·수동 요청이 먼저 돌아도 `DEGRADED` 가 되지 않는다. 거부된 내부 제출은 로그로
  남긴다. .6 에서 그 기록을 만든 뒤 gstApp·ord·vcm 을 함께 죽이면 camera16 은 rc=70 을 8회 남기고 파일 감시
  사다리가 47초 뒤 gstApp 을 띄울 때까지 조각이 없었다. 수정본은 ord·vcm(+10초)과 gstApp(+20초)을 되살렸고
  `DEGRADED` 는 없었다. RUNNING 중 ord·vcm 을 죽인 수동 `gstapp_restart` 는 camera16 에서 `DEGRADED`, 수정본에서
  `SUCCEEDED`(10초 안에 `ACTIVE`)였다.
- **재생 뒤 liveness**(#213, PR #215): 앞선 재생이 남긴 시작 마커 때문에 BG 가 갓 뜬 gstApp 을 재생 중으로 보고
  끊김 플래그 15 를 세워, liveness 가 물러나고 60/180초 끊김 사다리만 복구를 맡았다. 이제 `cam_start_gstapp` 이
  앱을 띄우기 전에 마커를 지우고, BG 는 마커가 있고 카메라 앱 프로세스가 돌 때만 링크를 점검한다. 앱이 없는
  동안 보존한 끊김 episode 는 다음 측정에서 grace 를 새로 연다. .6 에서 재생 뒤 prepare 가 실패하면 약 16초
  뒤 liveness 가 gstApp 을 다시 띄웠다. camera16 은 74초 동안 재기동 없이 사다리의 `module_reload` 로만 회복했다.
- **죽은 기동 유예·init 쿨다운 제거**(#214, PR #217): `BG_Check_for_pim.sh`·`chk_cam_operate.sh`·`cam_state.sh`·
  guardian 의 유예·쿨다운 판정은 리팩터 b6b70a9 뒤로 아무도 쓰지 않는 타임스탬프를 읽어 늘 거짓이었다. 이를
  지우고 이미 돌던 분기만 남겨 판정은 바뀌지 않는다(끊김 사다리 old/new 차등 504건 모두 같음).
  `/tmp/cam_state/last_init_ts`·`last_start_ts` 는 더 만들지 않고 guardian 상태 보고는 여전히 0 을 낸다. 쿨다운이
  원래 막으려던 두 창은 #216 에서 다룬다.
- gstApp(`bfb3af7`)·imx-gst(`libgstmultifile.so` `ed36938`, `libgstrtspserver` `5ea8b13`)·imx-vpu(`libgstvpu.so`
  `d61eaf9`, `libfslvpuwrap` `1f55ed4`)·imx-hantro(`c37edf1`)·`max9296.ko`(`172a76a`)는 그대로다. 각 저장소 최신
  소스의 빌드다(2026-10-21 확인: 로컬 HEAD = `git ls-remote` 헤드, imx-gst `gst-rtsp-server/` 는 `5ea8b13`→`ed36938`
  변경 없음, imx-vpu `imx-vpuwrap/` 는 `1f55ed4`→`d61eaf9` 변경 없음, max9296 의 `172a76a` 뒤 커밋은 문서·증적뿐).
- 설치 뒤 재부팅한다(camera16 과 같다).

## 최신 변경사항 (2026-10-20) — camera16 / gstApp 종료 마지막 조각·저널 사본 끝부분·재기동 직후 파일 검사 (이슈 #205·#190, gstApp #142, PR #207·#208)

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera16`으로 올렸다.
- **gstApp 종료 때 마지막 조각**(gstApp #143·#144): `gstApp` 을 gstApp `bfb3af7` 로 다시 빌드했다.
  SIGTERM 을 받으면 EOS 를 보내고 최대 3초(`EOS_WAIT_SEC`, 단조 시계 기한) 기다린 뒤 NULL 로 간다.
  기다리는 동안 `splitmuxsink-fragment-closed` 를 평소 처리기로 넘겨 세션 완료 마커가 생기고,
  cam-operate 가 마지막 조각을 `/mnt/sd_cam` 으로 옮긴다. 이전에는 마지막 조각이 moov 없는 `.part` 로
  `/dev/shm` 에 남아 저장소에 들어가지 않았다. .6(camera15 스택, 같은 소스의 PR head 빌드)에서 5회
  종료(SIGTERM 4, `gstapp_stop` 1) 모두 4채널이 재생 가능한 파일로 `/mnt/sd_cam` 에 들어갔고, SIGTERM
  →종료는 약 0.45초로 그대로였다.
- **저널 사본이 이전 부팅 끝부분을 지킨다**(#205, PR #207): `journald-snapshot.sh` 가 쓰는 중인 저널을
  부팅마다 다른 이름 `<이름>@live-<boot_id>.journal` 로 복사한다. 재부팅 뒤 첫 복사가 이전 부팅의 마지막
  회전 이후 기록을 덮지 않는다. 두 사본은 `sync -f` 한 번으로 함께 디스크에 내리고, cron·부팅·종료·creboot
  실행은 `flock -w 20` 으로 겹치지 않게 한다.
- **재기동 직후 파일 검사**(#190, PR #208): 앱이 `init_cooldown_sec`(40초)보다 어리고 그 세션의 첫 조각을
  아직 열지 않았으면 누락으로 판정하지 않는다. 보류는 `init_cooldown_sec` 를 넘지 않고 단조 시계로 잰다.
  `cam_start_gstapp` 이 앱을 띄우기 전에 세션 파일을 비운다. .4 에서 cam-operate 시작 +26초의 거짓
  `gstapp_restart` 가 사라졌고, 녹화 시작이 +43.4초에서 +34.9초로 당겨졌다.
- imx-gst(`libgstmultifile.so` `ed36938`, `libgstrtspserver` `5ea8b13`)·imx-vpu(`d61eaf9`)·
  imx-hantro(`c37edf1`)·`max9296.ko`(`172a76a`)는 그대로다. 각 저장소 최신 소스의 빌드다(2026-10-20 fetch 뒤
  확인: imx-gst `gst-rtsp-server/` 는 `5ea8b13`→`ed36938` 변경 없음, max9296 의 `172a76a` 뒤 커밋은 문서뿐).
- 설치 뒤 재부팅한다(camera15 와 같다).

## 최신 변경사항 (2026-10-19) — camera15 / VPU 모듈·gst-rtsp-server·splitmuxsink·VPU 플러그인 upstream 수정 (PR #202~#204, imx-hantro #1, imx-gst #1·#2, imx-vpu #47)

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera15`로 올렸다.
- **VPU 인코더 모듈**(PR #202, imx-hantro #1): `hantro_vc8000e_ext.ko` 를 imx-hantro `c37edf1` 빌드로
  바꿨다. upstream vc8000e 수정(nxp-imx linux-imx `9b03ccbcb27e`, LF-7711-7)이 들어 있어, 인코딩 완료
  대기의 200ms timeout 경로에서 `core_suspend_sem` 을 푼다. 이전에는 인터럽트를 한 번 놓치면 다음
  인코딩 시작이 무기한 기다렸고 다른 인코더도 멈췄다. #191 수정은 그대로 들어 있다.
- **gst-rtsp-server**(PR #203, imx-gst #1): 보드 순정 1.18.0 에 upstream 1.18.1~1.18.6 수정 11건(TCP
  TEARDOWN 데드락, 세션 timeout use-after-free 등)을 얹은 `libgstrtspserver-1.0.so.0.1800.0`(imx-gst
  `5ea8b13`)을 싣는다. `/usr/local/lib` 에 두고, ld.so 설정을 `pim.conf` → `00-pim.conf` 로 바꿔 이미지의
  `01-yocto.conf`(`/usr/lib`)보다 먼저 읽게 했다. 순정 `/usr/lib` 본은 dpkg 미소유라 건드리지 않는다.
  postrm 이 remove·purge 때 `ldconfig` 를 돌려 순정본으로 돌아간다.
- **splitmuxsink**(PR #204, imx-gst #2): 보드 순정 gst-plugins-good 1.18.0 multifile 플러그인에
  upstream splitmuxsink 수정 7건(빈 조각 분할, EOS 처리, 종료 교착, assert→오류, 종료 경로 잠금·참조
  누수)을 얹은 `libgstmultifile.so`(imx-gst `ed36938`)를 싣는다. `/opt/pim/lib/gstreamer-1.0` 에 두고,
  `start_cam.sh` 가 gstApp·PIMCAM 을 `GST_PLUGIN_PATH` 로 그 디렉터리를 먼저 찾게 해서 띄운다.
  `start_cam.sh` 를 거치지 않은 프로세스(수동 실행 등)는 순정 플러그인을 쓴다.
- **VPU GStreamer 플러그인**(imx-vpu PR #48, #47): `libgstvpu.so` 를 NXP upstream `85acd07`
  (MMFMWK-9055)을 백포트한 imx-vpu `d61eaf9` 로 다시 빌드했다. 플러그인이 GObject 가 아닌 포인터를
  `GST_DEBUG_OBJECT` 에 넘겨, GStreamer 디버그 수준 5 이상에서 vpuenc 시작 시 SIGSEGV 가 났다. 디버그
  로그를 쓰지 않으면 동작 변화는 없다. `libfslvpuwrap` 은 그대로다(`1f55ed4` 뒤 wrapper 소스 변경 없음).
- `gstApp`(`41b02dd`)·`max9296.ko`(`172a76a`)는 그대로다.
- 설치 뒤 재부팅한다. VPU 모듈 전환은 부팅 때 일어난다(camera14 와 같다). 패키지를 지우거나 camera14 로
  되돌리면 순정 gst-rtsp-server·multifile 플러그인으로 돌아간다.

## 최신 변경사항 (2026-10-19) — camera14 / VPU 인코더 누수 수정·AP1302 기동 확인 (이슈 #191·#194·#196, max9296 #110·#111)

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera14`로 올렸다.
- **VPU 인코더 예약 누수**(#191·#194, PR #195): 내장 VC8000E 인코더 드라이버는 예약한 스레드가
  장치를 닫을 때만 코어 예약을 풀어, gstApp 을 강제 종료하면 예약이 남고 이후 인코딩이 재부팅
  전까지 멈췄다. 열린 파일 기준으로 푸는 `hantro_vc8000e_ext.ko`(`jhw7500/imx-hantro`)와, 부팅 때
  cam-operate 보다 먼저 인코더 장치를 그 모듈로 옮기는 `pim-vpu-driver.service`를 싣는다.
- **전환 단계 보강**(#196, PR #197~#200): 장치를 열거나 매핑한 프로세스가 있으면(`/proc/*/fd`·
  `/proc/*/map_files` 를 문자 장치 번호로 비교), cam-operate 가 inactive·failed 가 아니면,
  `/run/pim-vpu-driver.lock` 을 다른 실행이 쥐고 있으면 건너뛴다. 전환이 시간 초과되거나 인코더가
  드라이버 없이 남으면 `ExecStopPost=vpu_driver_swap.sh --recover` 가 내장 드라이버로 되돌리고,
  되돌리기까지 실패하면 유닛이 실패로 끝난다. `docs/imx-hantro/build-deploy.md` 참조.
- **max9296 `172a76a`**(max9296 PR #112·#116): FSYNC 상태를 펄스 잠금 안에서 기록해 정지한 스트림이
  RUNNING 으로 되살아나지 않는다(#111). 콜드 초기화가 AP1302 기동을 ISP 마다 R0x2000 으로 다운로드
  전·뒤·설정 뒤에 확인하고, 기동하지 않은 ISP 가 있으면 prepare 를 0 이 아닌 errno 로 실패시킨다
  (#110, 이전에는 출력만 0 이고 성공 보고). 커널 로그 `AP1302 boot check failed`/`boot check passed`
  와 health_raw 필드 `isp_boot` 가 생겼다. ISP 가 기동하지 않는 카메라가 달린 보드에서는 이제
  prepare 실패로 드러난다.
- `gstApp` 은 그대로다(`41b02dd`).
- postinst 는 `pim-vpu-driver` 를 enable 만 하므로 전환은 다음 부팅부터 일어난다. 설치 뒤 재부팅한다.

## 최신 변경사항 (2026-10-14) — camera13 / 복구 요청·정지 처리 시간 (이슈 #150·#168)

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera13`으로 올렸다. 보드에 패키지로 설치된 것은
  `camera12`이고, 그 뒤 PR #153~#187 이 `cam_recovery.sh`·`cam_recovery_actions.sh`·
  `cam_operate_control.sh`·`cam_liveness.sh`·`chk_cam_operate.sh`를 바꿨다.
- **#150 복구 요청 처리 비용**(PR #153~#167): 요청 한 건이 띄우는 jq 를 줄였다(예산
  테스트 기준 `gstapp_restart` 118→33회). 판정(69/70/75/64 거부)은 바꾸지 않았다.
  보드에서 접수→액션 시작이 22~27초에서 10초로, 생성→완료가 49~50초에서 19~20초로
  줄었다.
- **#168 추가 단축**(PR #169~#183): 데몬 루프 대기를 전경 `sleep` 하나로 하고 그 pid 를
  `/run/pim-camera/monitor_wait.pid`에 내놓는다. submit 이 그 sleep 만 끝내 새 요청을
  바로 집는다(#183). 남은 jq 도 더 줄였다(`gstapp_restart` 예산 33→20회). 보드에서
  접수→액션 시작 5.2초(4~7), 생성→완료 11.2초(10~13)다.
- **정지 경로**(PR #184~#187): `systemctl restart cam-operate`가 데몬 TERM trap 과
  `cam_operate_stop.sh --systemd` 중 누가 복구 잠금을 먼저 잡느냐에 따라 약 17초와 약
  35초로 갈렸다(#183 뒤로는 대부분 35초). 정지 스크립트가 데몬의 대기 sleep 을 끝내고
  양보해 데몬이 정지를 맡게 했고(#184), 정지 경로의 jq 를 줄였고(#185·#187), 시작 직후
  정지에서 trap 이 끊긴 `read`의 탭 IFS 로 돌던 결함을 고쳤다(#186). 보드(master
  `32b0b79`)에서 restart 10회 모두 데몬이 정지를 맡았고 9.6~9.8초였다.
- 설치 후 재부팅이 필요하다(camera10 항목의 설치 주의와 같다).

## 최신 변경사항 (2026-10-07) — camera12 / 재부팅 뒤 liveness gstApp 재기동 (이슈 #149)

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera12`로 올렸다. 보드에 설치된 `camera11` 이후
  PR #151(이슈 #149)이 `cam_liveness.sh`를 바꿨다.
- **#149**: liveness 의 `_cl_gstapp_failures`가 마지막 `gstapp_restart` 요청의 결과
  파일을 무조건 요구했는데, 결과는 RuntimeDirectory(`/run/pim-camera`, tmpfs)에 있고
  state·이력은 `/var/lib`에 남는다. 재부팅(그리고 RuntimeDirectoryPreserve 가 없어
  `cam-operate` 재시작) 뒤 그 파일만 사라져 매 틱 rc=70 으로 gstApp 재기동을 제출하지
  못했다 — camera11 보드에서 `kill_test.sh` 뒤 약 4분 미녹화로 관측. 결과 파일이 없을
  때만 기록된 소유자가 더는 살아 있지 않은지로 판단하도록 고쳤다(같은 부팅·소유자
  생존·결과 부재는 여전히 fail-closed).
- 설치 후 재부팅이 필요하다(camera10 항목의 설치 주의와 같다).

## 최신 변경사항 (2026-10-06) — camera11 / vsd 호출 경로 (이슈 #146)

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera11`로 올렸다. 보드에 설치된 `camera10`
  이후 PR #147(이슈 #146)이 vsd 소스를 바꿔 vsd 바이너리가 달라진다.
- **#146 vsd 호출 경로**: `vsd`가 `/opt/pim/bin/fwdriver`(TCP 펌웨어 업그레이드)와
  `/opt/pim/bin/init.py`(설정 재적재)를 호출했지만 두 파일은 `/opt/cis/bin`에만
  설치된다. 2024-05-10 vsd 커밋이 바로 옆 `update_network` 호출만 옮기고 남긴 것을
  같은 방식으로 고쳤다. 이 버전부터 vsd 의 펌웨어 업그레이드 요청이 실제로
  `fwdriver`를 실행한다. `init.py`는 cis 런타임 의존성(`serial`·`psutil`)이 보드에
  없어 여전히 import 단계에서 실패하므로 설정 재적재 동작은 바뀌지 않는다.
- `cam-operate.service`의 `PIM_CAMERA_ACTION_LOG` 주석을 실제 근거로 고쳤다(주석만
  변경, 동작 동일): 평상시 같은 진단은 journald 스냅샷에도 있고, 전용 파일은 eMMC
  mode 3·4 와 휘발성 저널(`RuntimeMaxUse=1M`) 회전 때를 위해 남긴다.
- 설치 후 재부팅이 필요하다(camera10 항목의 설치 주의와 같다).

## 최신 변경사항 (2026-10-06) — camera10 / 이슈 #140·#141 진단

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera10`으로 올렸다. 보드에 설치된 `camera9`
  이후 `dist/`에 PR #142(이슈 #140)와 PR #143(이슈 #141 좁힌 범위)이 들어왔다.
  같은 문자열로 두 내용을 담으면 `dpkg -l`로 구분할 수 없으므로 분리했다.
- **#140 재부팅 거부 식별**: `cam_action_reboot_fallback`이 `reboot` 출력을 받아,
  실패할 때만 `reboot refused rc=<rc> out=<systemd 출력>`을 남긴다. 구 코드도 rc 는
  남겼지만 systemd 의 거부 사유와 "거부"/"복구 실패"의 구분이 없었다.
- **#141 액션 진단 영속**: `cam-operate.service`에
  `Environment=PIM_CAMERA_ACTION_LOG=/var/lib/pim-camera/recovery/actions.log`를
  더했다. `StateDirectory` 아래라 재부팅 뒤에도 남는다. **평상시에는 같은 진단이
  이미 journald 스냅샷(`journald-snapshot.sh`, 매분, `/var/log/cantops/journald`)에도
  남는다** — 보존은 날짜 디렉터리 최대 30개이고 10GiB 를 넘으면 오래된 날부터 지우므로
  로그가 많을 때는 30일보다 짧다. 이 파일의 고유 가치는 eMMC mode 3(`chk_mmc.sh` 가
  journald `MaxLevelStore=err` 로 낮춰 notice 레벨인 plan·`action begin`/`ok` 가
  스냅샷에서 빠짐)과 mode 4(rsyslog·journald 정지)에서도 남는 것, 급전원 차단 시
  스냅샷의 최대 1분 공백, 작은 전용 파일이라는 점이다. 이슈 #141 은 "journald 회전으로 진단을 잃는다"를 근거로 했으나 틀렸다
  (아래 정정 참조). 형식은
  `<epoch> <level> <line>`, 상한 `PIM_CAMERA_ACTION_LOG_MAX_BYTES`(기본 256KiB,
  최소 512B)이고 레코드는 상한의 1/4 로 **앞을 남기고** 자른다. 길이는 바이트로
  센다 — 보드의 `cam-operate`는 `LANG=C.UTF-8`로 돈다(preinst 가 설정, 실측).
  plan 기록(`_coc_plan_log`)도 같은 writer 를 탄다. 기록 실패는 흡수되어 복구
  액션을 깨뜨리지 않는다. 이력·state 스키마는 바꾸지 않았다.
- **설치 후 재부팅한다.** preinst 가 `cam-operate`와 `sd-mount`를 무조건 멈추고
  (`preinst:39`, `:41`) postinst 는 둘 다 다시 띄우지 않는다 — camera10 이전부터의
  동작이다. `cam-operate`는 `sd-mount`에 `After=`만 있어 시작해도 `sd-mount`를
  끌어오지 않는다. 바뀐 `.service`도 postinst 가 `daemon-reload`를 하지 않으므로
  재부팅에서 반영된다. 재부팅 전까지는 `cam-operate`가 내려가 있고, `sd-mount`의
  SD 재삽입·읽기전용 복구 감시 루프(`automnt_sd_for_emmc_boot.sh:139`)도 멈춰 있다
  — SD 마운트와 `sd_mount_flag`는 postinst 가 직접 복구하므로(`postinst:385-397`,
  #76) 녹화가 곧바로 RAM_ONLY 로 떨어지지는 않는다. `sd-mount`는 부팅 초기
  (`Before=sysinit.target`)용 유닛이라 런타임 수동 시작 절차는 검증하지 않았다.
- **정정**: 아래 camera9 항목의 "`reboot_fallback`이 `rc=1`로 끝나고 재부팅이
  발생하지 않은 것이 미해결"은 이후 반증됐다. 직접 제출한 `reboot_fallback`이
  실제로 보드를 재부팅했고, 이력은 설계대로 `RUNNING`/`interrupted=true`로
  정산됐다. 그 rc=1 기록(`19ffa910`, 2026-09-09)은 운영 장애가 아니라 고장 주입
  시험(`source=task10-fault-chain`, `reason=verify-module-hard-reboot-escalation`)
  이었고, 그 시각의 journald 스냅샷에 재부팅 시도·거부 메시지는 없다.
- **정정 (#141 근거)**: "단계 이름이 journald 회전으로 사라져 실패 4건의 원인을
  잃었다"는 틀렸다. 운영 실패 4건(startup `camera_hard_reset`) 중 3건(9/9, 9/11,
  9/15 04:51 UTC)은 단계 이름을 남기는 `_cra_fail`(`9987dfb`, 9/15 05:12 UTC)
  **도입 전**이라 어느 채널에도 기록될 수 없었고, 나머지 1건(9/22 `455f4a57`)은
  journald 스냅샷에 `step=verify_camera_ready rc=1` 로 남아 있다.
- `errno` 캡처(이슈 #141 잔여)는 이 범위가 아니다.

## 최신 변경사항 (2026-10-06) — camera9 / 이슈 #61 요구 4·5

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera9`로 올렸다. `camera8`은 2026-10-03에
  보드에 설치한 내용이고, 그 뒤 이슈 #61 요구 4·5 구현(PR #138)이 `dist/`에
  들어왔다. 같은 문자열로 두 내용을 담으면 `dpkg -l`로 구분할 수 없으므로
  분리했다 — camera7 이 95커밋을 한 문자열에 담고 있던 것과 같은 부류다.
- **요구 4 (소요 시간)**: `cam-recoveryctl status --json`에 새 top-level
  `derived.actions.<action>.last_duration_s`를 더했다. `finished_at -
  started_at` 파생이고 **영속 state 에 저장하지 않는다** — `_cr_state_valid`가
  액션별 키를 정확히 9개로 단정하고 `_cr_state_init`은 기존 파일 검증 실패 시
  복구 없이 1을 돌려주므로, 필드를 늘리면 이미 배포된 보드의 `state.json`이
  무효가 되어 업그레이드 후 복구가 동작하지 않는다. 단위는 초다.
- **요구 5 (health 출력)**: shadow 집계에 읽기 전용 `recovery` 블록을 더했다.
  `/var/lib/pim-camera/recovery/state.json`을 투영하고, 부재·손상·형태불일치는
  `{"available":false,"actions":{}}`로 보고해 집계를 실패시키지 않는다.
  `--recovery-state` 인자를 추가했다. `health-v1.schema.json`은 producer→healthd
  **입력** 계약이라 건드리지 않았고, `recovery_requested`는 shadow 불변식이라
  재사용하지 않았다.
- `errno`는 이번 범위에서 제외했다 — 캡처 경로가 0건이고 rc 가 이미 액션의
  exit code 를 운반한다. 11개 액션 단계 배관이 필요해 별건으로 둔다.
- 보드 수락 테스트(camera8 설치본 기준)에서 완료조건 1·2·3·4·5·6이 충족됐고,
  조건 7은 에스컬레이션 기록은 충족이나 `reboot_fallback`이 `rc=1`로 끝나고
  재부팅이 발생하지 않은 것이 미해결이다.
  → 이후 반증됨. camera10 항목의 정정을 본다.

## 최신 변경사항 (2026-10-03) — camera8 / 전달 버전 분리

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera8`로 올렸다. `camera7`은 2026-09-09
  `aee7782` 이후의 `dist/` 변경 95커밋을 같은 문자열로 담고 있었고 그 안에
  드라이버 교체와 postinst 동작 변경이 들어 있다. 설치본을 `dpkg -l`로 구분할
  수 없는 상태였으므로 버전을 분리했다.
- MAX9296 드라이버를 source `0df95e9` 빌드로 갱신했다(srcversion
  `7F99CB433CAC065390A1E71`). 전원이 꺼진 부품에 prepare 를 시도하면 첫 i2c
  쓰기 전에 `-ENODEV`로 거부한다. 한쪽만 unbind 후 bind 하는 복구 경로가
  거부되고, 지원되는 복구 경로는 모듈 전체 재적재 또는 `cam-operate.service`
  재시작이다. `powerdown-gpios`를 선언한 보드에만 적용된다.
- gstApp(`40467e7`)과 imx-vpu 바이너리 `libgstvpu.so`,
  `libfslvpuwrap.so.3.0.0`(`758b3b1`)를 각 저장소 빌드로 갱신했다.
- ORD 재시작 경로를 `ord-operate.service` 단일 소유권으로 통일했고(#89), VSD는
  기동 실패 시 active 로 남지 않고 non-zero 로 종료한다.
- 레거시 래퍼 `kill_test.sh`, `init_cam.sh`, `cam_hard_reset.sh`,
  `restart_app.sh`, `start_cam.sh`는 `cam-recoveryctl request` 위임만 남겼다.
  죽은 복구 호출을 제거했고 `--no-wait`를 받는다(이슈 #61).
- `postinst`는 `iio-sensor-proxy`를 mask 하고(#51), 설정 glob 이 2개 이상
  일치할 때 `[` 가 오류를 내던 두 지점을 `globHasFile` 로 대체했다(#122).
- 같은 페이로드를 2026-10-03 `pim-camera-v016`에 설치해 검증했다 —
  `iio-sensor-proxy` masked, 적재된 `srcversion` 이 `00FEDDF6…`에서
  `7F99CB43…`로 이동, owner 가 10초에 `ACTIVE`, gstApp 1 / video node 5 /
  `CSI output enabled` 4, 새 ENODEV 게이트 0회 발동, `Error i2c write` 0줄.
  그 설치는 `camera7` 라벨로 나갔고, 이 버전 분리가 필요했던 이유가 그것이다.

## 최신 변경사항 (2026-09-10) — #89 ORD 단일 systemd 소유권

- recovery, apply-config, startup, liveness의 ORD 재시작 경로를 모두
  `ord-operate.service`로 통일하고, 공용 consumer launcher의 직접 `ord` 실행을
  거부하도록 했다. 중지는 systemd unit을 기준으로 하며, recovery readiness는
  active unit과 초기화를 끝낸 동일 systemd invocation의 원자적 marker를 함께 확인한다.
- ORD 초기화 실패는 `main()`에서 즉시 non-zero로 반환한다. TCP bind 충돌 로그에는
  bind 주소, 포트, 보존된 `errno` 번호와 설명을 함께 남긴다.
- 직접 실행 차단, unit 기반 stop/restart, 지연 init 실패의 readiness 전파, init 실패
  종료 코드, 실제 loopback 포트 충돌 진단을 회귀 테스트로 고정했다.

## 최신 변경사항 (2026-09-09) — camera7 / cam-operate 직렬 recovery lifecycle

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera7`로 올리고 runtime/recovery engine을
  systemd와 Debian lifecycle에 연결했다.
- `cam-operate.service`가 `/run/pim-camera`와 `/var/lib/pim-camera`를 소유하고,
  control-group stop과 90초 stop timeout 아래에서 recovery child를 함께 정리한다.
- `pim-camera-config.service`는 source prerequisite guard로 한정했다. capture/shadow
  unit은 cam-operate 뒤에서 단일 merged runtime을 조건으로 시작한다.
- `ord-operate.service`의 autonomous restart와 install target을 제거하고 cam-operate의
  manual executor boundary로 묶었다. package upgrade는 cam-operate를 sd-mount보다 먼저
  중지하며, 설치 시 stale ORD enablement를 disable하되 unit을 mask하지 않는다.
- `cam-recoveryctl` command link와 한 release wrapper 실행 권한을 package contract에
  추가하고 dependency를 `python3`, `python3-yaml`, `jq`, `util-linux`, `procps`로
  명시했다.
- persistent counter/history가 있는 `/var/lib/pim-camera`는 upgrade, remove, purge에서
  삭제하지 않는다.
- 운영 문서를 startup/apply-config/manual runtime test, BUSY/exit/sentinel,
  `ACTIVE`/`DEGRADED`, source/runtime consumer 경계 중심으로 교체했다. 외부
  `pim-check` 연동과 target acceptance는 별도 경계다.

## 최신 변경사항 (2026-09-01) — camera6 / gstApp 설정 파서 안전성 통합

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera6`로 올리고, GitHub `master`
  `77a2635`에서 clean-built한 gstApp을 반영했다.
- camera5의 MAX9296 2.11, 640x360 최대 120 FPS, crop/zoom 및 고속 수동 노출
  동작은 그대로 유지한다.
- 잘못된 edgeconf 배열을 기동 중 조용히 보정하지 않고 파서 단계에서 거부하도록
  강화했다. 정상 edgeconf의 기존 카메라 동작에는 변화가 없다.
- camera5는 `pim-camera-v016`에서 설치·런타임 검증했다. camera6의 추가분은
  gstApp parser 변경뿐이며 host parser 59개, MAX9296 controls 111개,
  prepare 1117개 시험과 i.MX8 clean cross-build로 검증했다.

## 최신 변경사항 (2026-09-01) — MAX9296 2.11 / 고속 수동 노출 경고 후 적용

- 전달 패키지를 `pim-mp 0.6.3+jhw.camera5`로 구분하고 clean-built
  max9296 2.11과 gstApp을 반영했다.
- max9296와 gstApp의 30 FPS 초과 수동 노출 정책을 `-EBUSY` 거부에서 경고 후
  적용으로 변경했다. 640x360@120에서 `ae_on=false`와 JSON `exp_time`을 함께
  지정하면 기동 시 `0x500c`에 적용되며, 실행 중 V4L2 `exp_time`/
  `exp_time_chX` 변경도 가능하다.
- 30 FPS는 쓰기 금지선이 아니라 기존 qualification 경고 기준으로 유지한다.
  모드가 허용하지 않는 FPS는 계속 I2C 전에 `-EINVAL`로 거부한다.
- 120 FPS frame period는 약 8,333 us이므로 10,000 us보다 짧은
  `exp_time=5000`부터 시험하는 것을 권장한다. frame period 이상 값도 쓰기는
  진행하지만 `over_period=1` 경고를 남긴다.
- 고속 AE auto 기동의 exposure seed 생략, 30 FPS 이하의 기존 동작과 수동 WB
  `0x510a` 미사용 정책은 유지한다.
- host 검증 DEB는 `31,146,536 bytes`, SHA-256
  `ac46a0191da33d48a30e733098aebef3a6d1844895ea2e1fe07c0daf9c85f681`이다.
  타겟 camera5 설치·런타임 검증은 별도 수행한다.

## 최신 변경사항 (2026-08-31) — MAX9296 2.10 / 640x360 최대 120 FPS 요청

- clean-built max9296 2.10과 gstApp 640x360/crop/single-slot 바이너리를 반영했다.
- PIM 기본 edgeconf를 `640x360@30`, `crop_enable=false`, `dz=100`, 채널 중심
  32768로 설정하고 별도 병합 fragment를 패키지 config에 추가했다.
- 기존 설정은 `update_edgeconf.sh`가 누락된 crop 키만 backfill하며 운영자가 지정한
  enable/배율/중심은 보존한다.
- `led_flash.flash_delay`도 누락된 레거시 값에만 128을 backfill하고 명시값은
  보존한다. 활성 AR0234의 delay 128이 640x360@120 전달률을 낮추는 보드 실측에
  따라 `max9296_640x360_120_fragment.json`은 모든 채널 delay 0과 AE auto를
  설정한다.
- FHD/HD/360p 출력 선택과 디지털 crop이 독립임을 배포 가이드에 명시했다.
- 일반 max9296 2.10 모듈은 640x360에서 1~120 FPS 요청을 허용한다. 별도
  qualification 모듈은 필요하지 않다. 단, 과거 실측 전달률은 약 113~115 FPS라
  정확한 120 FPS 전달을 보장하지 않으며 30 FPS 초과에서는 AE auto를 사용한다.
- `EXP_TIME(0x500c)` 수동 쓰기 안전 상한은 계속 30 FPS다. 31~120 FPS에서
  `exp_time`/`exp_time_chX` 및 수동 AE 전환은 I2C 쓰기 전에 거부한다.
- 1280x360 듀얼 판정을 포함한 `cam_fps_stack.sh`와 resource/UYVY/RGB565
  green-frame qualification 도구를 패키지에 동기화했다. 실제 ISI capture
  포맷은 `RGBP`이고 subdevice media-bus 포맷은 UYVY임을 구분했다.
- `pim-mp 0.6.3+jhw.camera3` 타겟 검증에서 packaged 120 fragment 적용 시
  ch0/ch1 sensor `117.5/118.9`, ISP `114.9/114.4`, CSI `113.3/113.1` FPS를
  확인했다. transport 오류는 0이고 strict 118.8 FPS 기준은 미달하므로 정확한
  120 FPS 전달은 보장하지 않는다. 30 FPS 원복 회귀는 양 채널 약 29.7~30.0 FPS다.

2026년 2월 이후 **23개 커밋**에서 다음과 같은 개선사항이 적용되었습니다.

---

## 📌 최신 변경사항 (2026-08-04) — edgeconf 채널별 인코더 튜닝 키

### 변경

edgeconf의 카메라 채널(ch0~ch3)에 `vpuenc_h264` 인코더 파라미터를 노출했다. 기존에
설정 가능한 것은 `bps`뿐이었고, `gop`은 구조체 필드만 있고 JSON 리더가 없어
컴파일 기본값에 고정돼 있었으며, `profile`/`quant`/`qp_min`/`qp_max`는 아예 세팅되지
않아 플러그인 기본값으로 동작했다.

**신규 채널 키** — 모두 `bps`와 같은 `[rec, rtsp]` 2원소 배열

| 키 | 범위 | 기본값 | 비고 |
| --- | --- | --- | --- |
| `gop` | 0~300 | `[0, 0]` | 키프레임 간격(프레임). **0 = fps 연동(1초 간격)** |
| `profile` | 9~12 | `[9, 9]` | 9=Baseline 10=Main 11=High 12=High10 |
| `quant` | -1~51 | `[-1, -1]` | 초기 QP, -1=자동 |
| `qp_min` | 0~51 | `[0, 0]` | 0 = 미설정(HW 기본값) |
| `qp_max` | 0~51 | `[0, 0]` | 0 = 미설정(HW 기본값) |

**기본값은 전부 종전 실효값과 동일하다** — 키를 추가하는 것만으로는 4채널 어디에도
동작 변화가 없다. 값을 바꿀 때만 달라진다. (`gop:[0,0]` + 기본 fps 15 → 15)

**`gop` 0의 의미** — gstApp이 기동 시 해당 스트림의 fps로 치환한다. fps를 바꾸면
키프레임 간격이 1초로 따라간다. 0을 인코더에 그대로 넘기지 않는 이유는, 플러그인의
주기 I프레임 판정(`gop_size && gop_count % gop_size`)이 0에서 죽고 VPU의
`idr_interval=0` 동작은 문서화돼 있지 않기 때문이다(VC8000E 라이브러리가 바이너리).
상한 300은 VPU wrapper의 `ENC_MAX_GOP_SIZE` — 초과분은 wrapper가 조용히 자른다.

**`bps` 0 = VBR, 범위 검사 제거** — `vpuenc_h264`의 `bitrate` property는 0을
"automatic"으로 문서화하고 있고, wrapper가 해상도·fps로 목표 레이트를
산출한다(1280×720@15 ≈ 2.2 Mbps). 종전에는 `check_arg()`가 `100..20000` 밖이라며
0을 거부하고 4096으로 되돌려 이 모드를 쓸 수 없었다.

이제 **0 이상이면 그대로 통과한다** — 상·하한 검사를 없앴다. wrapper의
`AdjustBitrate()`가 `VPU_ENC_MIN_BITRATE`(10 kbps) 미만은 0과 같은 자동값으로
대체하고 `VPU_ENC_MAX_BITRATE`(60000 kbps) 초과는 클램프하므로, gstApp의 범위
검사는 인코더가 이미 감당하는 값을 막을 뿐이었다. 음수만 거부한다.
0이면 기동 로그에 `ch<N> rec bps 0: encoder rate control is automatic (VBR)`.

**dist/pim/opt/pim/config/edgeconf_pim_base.json, edgeconf_cis_base.json**
- ch0~ch3 4채널에 위 5개 키 추가.

**dist/pim/opt/pim/bin/update_edgeconf.sh**
- 기존 기기용 backfill 블록 추가. `if . == null` 가드를 써서 운용 중 지정한 값은 보존.

**gstApp (별도 저장소 → dist/pim/usr/local/bin/gstApp)**
- `parser.cpp` JSON 리더에 5개 키 추가. `gop`은 그동안 구조체 필드만 있고 JSON에서
  읽히지 않아 `DEFAULT_GOP_SIZE`에 고정돼 있던 것을 이번에 연결.
- `check_arg()`에 범위 검증 + single-enc 시 rtsp 슬롯 rec 미러링 + `qp_min > qp_max` 거부.
  파싱된 5개 값을 채널별 요약 라인으로 로깅.
- `encoderBin.cpp` / `recordBin.cpp` / `rtspServerBin.cpp` 세 인코더 경로 모두 edgeconf
  값을 적용. 종전에는 `bitrate`와 `gop-size`만 넘겼다.
- `profile`은 i.MX8MP에서만, `qp-min`/`qp-max`는 i.MX8MP와 i.MX8MM에서만 플러그인이
  install하는 property라 `enc_set_optional_int()`로 존재 확인 후 세팅. 없으면 GLib 경고
  대신 `encoder has no '<속성>' property` 로그를 남기고 건너뛴다.
- `DEFAULT_GOP_SIZE`를 0(fps 연동)으로 두고, `check_arg()`가 해당 스트림 fps로 치환.
  기본 fps 15 기준 15가 되어 종전 실효값과 같다.
- **런타임 `set bps` / `set gop` 경로도 같은 상수로 통일했다.** 종전에는 edgeconf 경로와
  판정이 달랐다 — `set bps`는 `0..9999`(edgeconf 경로의 당시 상한 20000과 불일치),
  `set gop`은 `0..100`(상한이 `MAX_GOP_SIZE` 300과 불일치)이었다.
  특히 `set gop rec 0`은 검증을 통과해 `g_object_set(enc, "gop-size", 0)`을 그대로
  실행했다 — edgeconf 경로에서 0을 fps로 치환하는 것과 어긋나고, 0은 인코더에
  도달하면 안 되는 값이다. 이제 런타임 경로도 채널별 fps로 치환한다.
  `set bps`도 edgeconf와 같이 음수만 거부한다(종전 상한 9999 제거).
- `setBitrate()` 파라미터를 `guint16` → `gint` 로 넓혔다. 호출부는 `gint` 를 넘기는데
  세 Bin 의 시그니처가 `guint16` 이라 65535 초과 값이 잘렸다(`set bps rec 0 70000`
  → `70000 & 0xFFFF` = 4464). 종전에는 `set bps` 의 `key > 9999` 검사가 우연히 이걸
  막고 있었으나 상한을 없애면서 드러났다. 이제 값이 그대로 인코더까지 가고,
  상한은 wrapper 의 `VPU_ENC_MAX_BITRATE`(60000 kbps) 클램프에 맡긴다.
  `setGop()` 은 `guint16` 유지 — `MAX_GOP_SIZE` 가 300 이라 절단이 불가능하다.

### 함께 수정한 기존 결함

**gstApp `parser.cpp` — `--grec*` 옵션 이름/바인딩 불일치**
- `--grec3`이 `cam[2]`에 묶여 있었고 `--grec0`이 두 번 등록되어 두 번째가 `cam[3]`에 묶여
  있었다. 결과적으로 `--grec2`는 존재하지 않았고 `--grec0`은 중복 long name이었다.
- `grec2`(→cam[2]) / `grec3`(→cam[3])로 정정. `--grtsp*`는 원래 정상이었다.

### 주의

- 배열 길이가 정확히 2가 아니면 gstApp이 해당 키를 통째로 무시하고 기본값을 쓴다.
  부팅 로그에서 키별 `array length mismatch (expected 2), keep defaults` 라인과
  요약 `!!! N config error(s) in edgeconf` 라인을 확인할 것.
- single-encoder 모드(프로덕션 기본)에서는 rtsp 슬롯이 rec 값으로 강제 정렬된다.
  `[a, b]`를 다르게 적어도 실제로는 둘 다 `a`가 쓰인다.
- JSON과 gstApp 바이너리 중 한쪽만 갱신해도 기본값이 종전 실효값과 같아 동작은 유지된다.
  다만 새 키로 값을 조정하려면 양쪽 다 필요하다.

---

## 변경사항 (2026-05-15) — FINAL STALL 사일런트 정체 차단

### 문제

영상 fragment(.part)는 매분 생성되는데 final 디렉토리(/mnt/sd_cam)에 도착하지 않는 사일런트 정체.
기존 헬스체크는 tmp_path 라이브니스만 확인하여 "정상"으로 보고했고, final_path 도착은 누구도 검사하지 않았다.
근인은 gstApp Snap-back split 시점에 vcm가 mtime change resync로 첫 분기점 처리를 skip하여
`/tmp/session_<ts>.srt_done` 마커가 영구 누락 → `.all_done` 미생성 → `MovePartFile` 미발동.

### 변경

**vcm/tcpServer.cpp**
- `_TVcmConf.srt_enable` 디폴트 TRUE → **FALSE** (gstApp/chk_cam_operate.sh와 일치). ord_vcm_conf.json에 키가
  없으면 SRT 비활성으로 일관 동작.
- 메인 split-point 핸들러에서 `prefixFileName`이 비어있을 때 (시작 직후 / resync 직후) 직전 세션의 timestamp를
  시간 계산으로 만들어 `srt_done` 생성. recording_time(분) 비례. vhl_name underscore-safe (끝에서 13자 추출).

**chk_cam_operate.sh**
- 신규 `CheckFinalArrival()` 함수. 60초 주기로 final_path_cfg에서 `${vhl_name}_*` 파일의 최근 `rec_min×2`분
  도착 여부 검사. heartbeat(`/tmp/cam_last_final_ts`) 우선, `find -mmin` fallback.
- 정체 시 escalation: stall_cnt 1~2 → `kill_test.sh`, 3~4 → `init_cam.sh`, 5+ → `reboot` (file_chk_reboot=true 시).
- 진입 가드: RAM-only 모드, 녹화 비활성(cap_record_en=false), restart/init/kill_flag 진행 중에는 자동 skip.
- `MovePartFile` Stage 2 mv 성공 후 `/tmp/cam_last_final_ts` heartbeat 갱신 (mv가 mtime을 보존하는
  특성 우회).
- 텔레메트리 1줄: `/tmp/cam_final_health` = `<status> <metric> <window_min> <epoch>`.

**pim_guardian.py**
- `_collect_*` 결과에 `final_health_status`/`metric`/`window_min`/`epoch`/`heartbeat_epoch` 필드 추가.
  외부 fleet 모니터링에서 정체를 즉시 감지 가능.

### 당시 운영자 작업 (역사 기록)

> 아래 `audit_srt_enable.sh`, `migrate_srt_enable.sh`는 당시 rollout용 일회성
> 도구였으며 이후 제거됐다. 현재 운영에서는 실행하지 말고 `jq`로 값을 확인한 뒤
> 승인된 설정 배포 절차로 `srt_enable`을 명시한다.

1. 당시 fleet 단말에서 `tools/audit_srt_enable.sh`로 srt_enable 키 누락 단말을 식별했다.
2. 당시 누락 단말에 `tools/migrate_srt_enable.sh true`를 적용해 명시값과 백업을 만들었다.
3. 새 vcm binary + chk_cam_operate.sh 배포.
4. `docs/runbook_final_stall.md` 운영자 공유.
5. `test/test_final_stall_scenarios.md` 의 S1~S10 시나리오 1개 단말에서 통과 검증.

---

## 📌 변경사항 (2026-02-11)

### gstApp v1.4 (PR #21, #22)
- 파이프라인 큐 저지연 튜닝 (100~200ms) 및 컴팩트 기본값 적용
- **전 채널 키프레임 동시 동기화**: `force-keyunit` 제어로 채널 간 분할 시차 최소화 (ms 수준)
- FragmentClosedEvent 오브젝트 풀링
- 고빈도 버스 메시지 필터링 (main.cpp -200줄/+42줄)
- 시간 기반 큐 사이징, `queue_tune` JSON 설정
- SIGTERM 핸들러 (그레이스풀 셧다운)
- Mutex 범위 최소화, 안전한 파일 쓰기

### MAX9296 v2.0 (커널 패닉 3건 수정)
- [CRITICAL] kthread_stop UAF: `get_task_struct()`/`put_task_struct()` 참조 관리
- [HIGH] 듀얼 모드 peer UAF: 4-phase remove 재설계
- [MEDIUM] soft lockup: `msleep_interruptible()` 전환
- probe 실패 경로 리소스 누수 수정

### RAW → BMP 병렬 변환 유틸리티
- `convert_raw_to_bmp_parallel.py` (441줄): multiprocessing 기반 4코어 병렬 변환
- Pillow 10.4.0 ARM64 wheel 패키지 포함 (`upgrade_file/pip/`)
- 루프 모드, 자동 포맷 감지, syslog 로깅

### ORD v4.8.1
- `waitingDisk()`에서 `checkSD()` 활성화 — 디스크 대기 시 SD 카드 상태 확인

### 시스템 신뢰성 및 복구 전략 강화
- **무중단 카메라 복구**: 연결 해제 시 앱 재시작 대신 **300초 주기 `init_cam.sh` 실행**으로 하드웨어 복구 시도 (chk_cam_operate.sh)
- **RTC 시간 자동 복구**: RTC 방전 감지 시 fake-hwclock 기반 시간 복구 및 **RTC 강제 재가동(`hwclock -w`)** (fake-hwclock.sh)
- **그레이스풀 셧다운**: SIGTERM 신호 수신 시 파이프라인 안전 종료(EOS) 및 파일 마감 (gstApp)

### 런타임 스크립트 및 설정 개선
- **설정 마이그레이션** (`update_edgeconf.sh`): JSON 검증 + 자동 백업, `queue_tune`/`rtsp_tune` 자동 마이그레이션
- **녹화 파일 관리** (`chk_cam_operate.sh`): 2단계 파일 이동, 스테일 .part 정리, 세션 기반 보관 정책
- **SD 카드 마운트** (`automnt_sd_for_emmc_boot.sh`): Read-Only 즉시 대응 및 RAM 모드 폴백
- **카메라 수동 제어**: AE On/Off 및 수동 노출/게인 제어 스크립트 추가

### 빌드/배포 인프라
- **Docker 빌드 환경** (`docker/`): Ubuntu 20.04 ARM64 + QEMU로 타겟 호환 바이너리 생성 (GLIBC 2.31)
  - `Dockerfile`, `build-image.sh`, `build.sh`, `.dockerignore`, `README.md`
- build.sh 전면 재설계: 선택적 모듈 빌드/클린 지원
- install_deb.sh: 패키지 설치 자동화
- `test/rsync_pim.sh`: 빌드 결과물 rsync 배포 스크립트
- fake-hwclock 강화: RTC 재시도, 커널 로그, 드라이버 확인
- 설정 업데이트: edgeconf_pim_base.json, ord_vcm_conf.json

---

## 📌 이전 변경사항 요약

### 1. **서브모듈 업데이트**

#### ORD (On-board Recording Daemon) - v4.8
**26개 커밋 통합** (커밋: 8add3e3, 4c35fc5)

##### 보안 강화 (10개 개선)
- ✅ **입력 검증 및 인젝션 방지**
  - 디스크 정리 토큰 검증
  - 재활용 정리 토큰 검증
  - Tail 복사 파일 토큰 검증
  - RTC 시간 필드 검증
  - 쉘 사용 감소 (직접 파일 쓰기)

##### 메모리 안전성 (5개 개선)
- ✅ **버퍼 오버플로 방지**
  - fgets 버퍼 크기 수정: `fgets(tmp, sizeof(tmp), fp)`
  - Overlay 큐 요소 크기 수정: `MAX_DATA_LEN` 사용
  - TCP 패킷 길이 검증: TOhtData 제로 초기화

- ✅ **초기화 및 안전성**
  - TCP read 상태 초기화
  - QEMU 검증 및 메모리 안전 경로 폴백
  - JSON-C 내부 포인터 저장 방지

##### 네트워크 및 IPC (4개 개선)
- ✅ **부분 TCP 전송 처리**: `send(MSG_DONTWAIT)` 루프
- ✅ **OPS 오버레이 JSON 처리**: parsed offset 전송
- ✅ **msgq Full 처리**: 수신자 다운 시 안전한 처리
- ✅ **msgq 리셋 후 재시도**: 자동 재전송

##### 스레드 안전성 (3개 개선)
- ✅ **스레드 조인 보호**: NULL 체크 추가
- ✅ **Redis 트리거 강화**: 스레드 라이프사이클 관리
- ✅ **max FD 재계산**: fd_sets 기반 정확한 계산

##### 디스크 관리
- ✅ **ext4 디스크 사용량 정확한 계산**: `disk_size_mnt = used + available`

##### 로깅
- ✅ **로그 태그 통합**: `[CPY]`, `[RDS]`, `[TCP]` 등 → `[EVT]`, `[OPS]`
- ✅ **로그 레벨 최적화**: overlay `INFO→DEBUG`, 버전 `EMERG→NOTICE`

##### 문서
- ✅ **설정 파일 예제**: `docs/edgeconf_pim.json`, `docs/ord_vcm_conf.json`

---

#### VCM (Vehicle Camera Manager) - v4.3
**20개 커밋 통합** (커밋: ddae101, 583baae, 4c35fc5)

##### SRT 강화 (5개 개선)
- ✅ **SRT Mutex 추가**: 멀티스레드 환경에서 안전한 SRT 데이터 접근
- ✅ **SRT Hardening**: 강화된 에러 처리 및 데이터 무결성
- ✅ **큐 크기 최적화**: 메모리 효율성 향상
- ✅ **Monotonic Clock 사용**: 시스템 시간 점프 대응 (NTP 동기화 안정성)
- ✅ **SRT Part 개선**: 부분 처리 로직 개선

##### 스레드 안전성 (5개 개선)
- ✅ **_TOpsData 스레드 잠금**: 멀티스레드 환경에서 안전한 OPS 데이터 접근
- ✅ **네트워크 FD 세트 Mutex**: `m_fdsMutex`로 `select()` 레이스 컨디션 방지
- ✅ **댕글링 포인터 해결**: TOpsData 메모리 접근 오류 방지
- ✅ **큐 데이터 손상 수정**: 큐 데이터 무결성 보장
- ✅ **강력한 IPC 에러 처리**: 안정적인 프로세스 간 통신

##### 성능 개선
- ✅ **비동기 파일 I/O**: 전용 워커 스레드 및 큐 기반 처리
  - 메인 스레드 블로킹 방지
  - I/O 처리량 증가

##### 보안
- ✅ **sprintf → snprintf**: 버퍼 오버플로 방지
- ✅ **system() 제거**: 쉘 인젝션 위험 제거

##### 경로 외부화 (2개 개선)
- ✅ **TVhlConf에 경로 필드 추가**: 하드코딩 경로를 설정으로 이동
- ✅ **동적 경로 변수 사용**: 배포 및 테스트 환경 유연성

##### 테스트
- ✅ **QEMU 검증 스위트**: 스마트 경로 폴백 및 자동화된 검증

##### 녹화 동기화
- ✅ **gstApp 동기화**: 분할 트리거 로직 동기화 (diff >= 0)
- ✅ **시작 신호 감지 개선**: 00s Snap-back 누락 방지
- ✅ **세션 완료 조정**: `.srt_done` 플래그 생성

##### 기타
- ✅ **메시지 큐 권한**: msgq perms 개선

---

### 2. **문서화**

#### V4L2 Control 가이드 (10e5154, 3cf08e3)
- ✅ **V4L2 컨트롤 사용 가이드 추가**: `dist/pim/opt/pim/docs/V4L2_CTRL_GUIDE.md` (232줄)
  - MAX9296 GMSL2 Deserializer + AP1302 ISP 제어
  - 채널별 커스텀 컨트롤 (gain, exposure, AE, AWB)
  - FSYNC 기반 FPS 제어 메커니즘
  - 사용 예시 및 설정 방법

---

### 3. **빌드 시스템**

#### build.sh 개선 (448038f)
- ✅ **clean 옵션 추가**: 빌드 아티팩트 정리 기능
  ```bash
  ./build.sh clean  # 빌드 산출물 삭제
  ./build.sh        # 일반 빌드
  ```

---

### 4. **녹화 시스템 강화**

#### 임시 파일 처리 강화 (eeeab4c)
**179줄 추가, 55줄 삭제**

##### automnt_sd_for_emmc_boot.sh
- ✅ **SD 카드 자동 마운트 강화**
  - 에러 처리 개선
  - 마운트 상태 검증

##### chk_cam_operate.sh
- ✅ **카메라 동작 체크 강화**
  - 임시 파일 처리 개선
  - part 파일 관리 강화
  - 에러 복구 메커니즘

##### kill_test.sh
- ✅ **카메라 재시작 강화**
  - 안전한 프로세스 종료
  - 리소스 정리 개선

---

### 5. **gstApp 바이너리**

#### 패키지된 바이너리 업데이트 (af7726a)
- ✅ **gstApp 바이너리 업데이트**
  - 최신 빌드 반영
  - 성능 개선 및 버그 수정 포함

---

## 📊 통계

| 구성요소 | 커밋 수 | 주요 개선사항 |
|---------|---------|--------------|
| **ORD** | 26개 | 보안 10개, 메모리 5개, 스레드 3개 |
| **VCM** | 20개 | SRT 5개, 스레드 5개, 성능 1개 |
| **gstApp** | 7개 (v1.4) | 저지연 튜닝, 오브젝트 풀링, 셧다운 |
| **MAX9296** | 3개 (v2.0) | 커널 패닉 3건, probe 누수 수정 |
| **런타임 스크립트** | 10개 | 설정 마이그레이션, 녹화 관리, 복구 전략 |
| **인프라** | 15개 | 빌드, Docker, fake-hwclock, 배포 |
| **문서** | 2개 | V4L2 가이드, 세션 라이프사이클 |
| **합계** | 23개 | 서브모듈 56개 커밋 통합 |

---

## 🏗️ 아키텍처

### PIM Package 구성

```
PIM Package
├── ORD (v4.8) - 이벤트 녹화 및 복사
│   ├── TCP Server (이벤트 수신)
│   ├── Event Copy Thread (영상 복사)
│   ├── OPS Thread (Redis 운행 데이터)
│   └── Disk Manager (디스크 관리)
│
├── VCM (v4.3) - 자막 생성 및 세션 관리
│   ├── SRT Thread (자막 생성)
│   ├── File I/O Worker (비동기 I/O)
│   ├── Network Thread (IPC)
│   └── Recording Sync (gstApp 동기화)
│
├── gstApp - GStreamer 기반 녹화
│   ├── V4L2 Source (카메라 캡처)
│   ├── Encoder (H.264/H.265)
│   ├── Muxer (MP4/MKV)
│   └── Split Controller (분할 녹화)
│
├── pim_gate - 게이트웨이
├── adab - ADAB 모듈
├── cism - CISM
└── 기타 유틸리티
```

---

## 🔒 보안 개선 요약

### ORD
- ✅ 입력 검증 및 인젝션 방지 (10개)
- ✅ 버퍼 오버플로 방지 (5개)

### VCM
- ✅ sprintf/system 제거 (1개)

### 녹화 스크립트
- ✅ 임시 파일 처리 강화

**총 16개의 보안 개선사항**

---

## 🚀 성능 개선 요약

### VCM
- ✅ 비동기 파일 I/O (워커 스레드 + 큐)
- ✅ 메인 스레드 블로킹 방지

### ORD
- ✅ ext4 디스크 사용량 정확한 계산
- ✅ 네트워크 처리 최적화

**총 4개의 성능 개선사항**

---

## 🧵 스레드 안전성 개선 요약

### ORD
- ✅ 스레드 조인 보호
- ✅ Redis 트리거 강화
- ✅ max FD 재계산

### VCM
- ✅ OPS 데이터 스레드 잠금
- ✅ 네트워크 FD 세트 Mutex
- ✅ SRT Mutex
- ✅ 댕글링 포인터 해결
- ✅ 큐 데이터 손상 수정

**총 8개의 스레드 안전성 개선사항**

---

## 📚 문서 개선

### 새로운 문서
- ✅ **V4L2_CTRL_GUIDE.md**: V4L2 컨트롤 사용 가이드 (232줄)
- ✅ **ord/RELEASE_NOTES.md**: ORD v4.8 릴리즈노트
- ✅ **vcm/RELEASE_NOTES.md**: VCM v4.3 릴리즈노트
- ✅ **ord/CHANGELOG.md**: ORD 변경사항 상세
- ✅ **vcm/CHANGELOG.md**: VCM 변경사항 상세
- ✅ **ord/docs/edgeconf_pim.json**: 시스템 설정 예제
- ✅ **ord/docs/ord_vcm_conf.json**: ORD/VCM 운영 설정 예제

---

## 🔧 빌드 및 배포

### 빌드 스크립트
```bash
# 전체 빌드
./build.sh

# 빌드 산출물 정리
./build.sh clean

# 서브모듈 업데이트
git submodule update --init --recursive
```

### 배포 구조
```
dist/pim/
├── opt/pim/
│   ├── bin/          # 실행 파일 및 스크립트
│   ├── docs/         # 문서 (V4L2_CTRL_GUIDE.md 등)
│   └── config/       # 설정 파일
└── ...
```

---

## ✅ 현재 상태

| 구성요소 | 버전 | 상태 | 품질 |
|---------|------|------|------|
| **ORD** | 4.8 | ✅ 프로덕션 | 보안 강화, 메모리 안전 |
| **VCM** | 4.3 | ✅ 프로덕션 | SRT 강화, 성능 개선 |
| **gstApp** | v1.4 | ✅ 프로덕션 | 저지연 최적화, 오브젝트 풀링 |
| **MAX9296** | v2.0 | ✅ 프로덕션 | 커널 패닉 3건 수정, 9.8/10 |
| **문서** | - | ✅ 완료 | V4L2 가이드, 세션 라이프사이클 |

---

## 🎯 주요 개선사항 하이라이트

### 보안 및 안정성
1. **입력 검증 강화**: 쉘 인젝션 방지, 토큰 검증
2. **메모리 안전성**: 버퍼 오버플로 방지, 댕글링 포인터 해결
3. **스레드 안전성**: Mutex 보호, 레이스 컨디션 방지

### 성능 및 효율성
1. **비동기 I/O**: 워커 스레드로 메인 스레드 보호
2. **디스크 관리**: 정확한 사용량 계산
3. **네트워크 최적화**: 부분 전송 처리

### 동기화 및 협업
1. **gstApp 동기화**: 정확한 분할 트리거
2. **세션 완료 조정**: .srt_done 플래그
3. **시간 안정성**: Monotonic clock 사용

### 유연성 및 유지보수성
1. **경로 외부화**: 설정 기반 경로 관리
2. **문서화**: 사용 가이드 및 설정 예제
3. **빌드 개선**: clean 옵션 추가

---

## 📝 마이그레이션 가이드

### 이전 버전 → 현재 버전

#### 1. 서브모듈 업데이트
```bash
git submodule update --init --recursive
```

#### 2. 재빌드
```bash
./build.sh clean
./build.sh
```

#### 3. 설정 확인
- `dist/pim/opt/pim/docs/V4L2_CTRL_GUIDE.md` 참고
- `ord/docs/edgeconf_pim.json` 설정 예제 확인
- `ord/docs/ord_vcm_conf.json` ORD/VCM 설정 확인

#### 4. 로그 태그 업데이트 (ORD)
```bash
# 이전 태그: [CPY] [RDS] [TCP] [OVL] [RTC] [OSS] [VER] [ERR]
# 새 태그: [EVT] [OPS]
```

---

## 🔗 관련 문서

### 통합 문서
- [`RELEASE_NOTES.md`](./RELEASE_NOTES.md) — PIM Package v0.5.8 통합 릴리즈 노트
- [`session-lifecycle.md`](./session-lifecycle.md) — 세션 라이프사이클 관리

### 서브 프로젝트 문서
- **gstApp**: [`RELEASE_NOTES_v1.4.md`](./gstApp/RELEASE_NOTES_v1.4.md) | [`RELEASE_NOTES_v1.3.md`](./gstApp/RELEASE_NOTES_v1.3.md) | [`RECORDING_SYNC_PLAN.md`](./gstApp/RECORDING_SYNC_PLAN.md) | [`PERFORMANCE_OPTIMIZATION_PLAN.md`](./gstApp/PERFORMANCE_OPTIMIZATION_PLAN.md)
- **ORD**: [`RELEASE_NOTES.md`](../ord/RELEASE_NOTES.md) | [`VERIFICATION_GUIDE_ORD.md`](../ord/docs/VERIFICATION_GUIDE_ORD.md) | [`edgeconf_pim.json`](../ord/docs/edgeconf_pim.json)
- **VCM**: [`VERIFICATION_GUIDE_VCM.md`](../vcm/docs/VERIFICATION_GUIDE_VCM.md)
- **MAX9296**: [`RELEASE_NOTES.md`](./max9296/RELEASE_NOTES.md) | [`CHANGELOG.md`](./max9296/CHANGELOG.md) | [`V4L2_CTRL_GUIDE.md`](./max9296/V4L2_CTRL_GUIDE.md)
- **설정 예제**: [`edgeconf_pim.json`](../ord/docs/edgeconf_pim.json) | [`ord_vcm_conf.json`](../ord/docs/ord_vcm_conf.json)

---

## 👥 Credits

이 릴리즈는 다음 기여자들의 노력으로 완성되었습니다:

- **Sisyphus AI**: ORD/VCM 보안 및 안정성 개선 (대부분의 커밋)
- **Claude Sonnet 4.5**: 문서화 및 통합
- **Gemini**: gstApp 성능 최적화 계획 수립 및 구현, 큐 튜닝, 동기화 로직 고도화
- **GLM**: 기술 자문 및 시스템 아키텍처 검토
- **hwjo**: 프로젝트 유지보수 및 통합

---

**Full Integration**: ORD v4.8 (26) + VCM v4.3 (20) + gstApp v1.4 (7) + MAX9296 v2.0 (3) + 인프라 (15) = 총 23 + 서브모듈 56 커밋
