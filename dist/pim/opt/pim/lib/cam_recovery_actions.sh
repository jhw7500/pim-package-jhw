#!/usr/bin/env bash
# The only library permitted to perform camera recovery side effects.

PIM_LIB="${PIM_LIB:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
PIM_BIN="${PIM_BIN:-$(cd "$PIM_LIB/../bin" && pwd)}"
PIM_CAMERA_RUNTIME_VALIDATOR="${PIM_CAMERA_RUNTIME_VALIDATOR:-$PIM_BIN/camera_runtime_config.py}"
PIM_CAMERA_SYSFS_ROOT="${PIM_CAMERA_SYSFS_ROOT:-/sys}"
PIM_CAMERA_DEVICE_ROOT="${PIM_CAMERA_DEVICE_ROOT:-/dev}"
PIM_CAMERA_START_CAM="${PIM_CAMERA_START_CAM:-$PIM_BIN/start_cam.sh}"
PIM_CAMERA_SYSTEMCTL="${PIM_CAMERA_SYSTEMCTL:-systemctl}"

if ! declare -F cam_owner_assert >/dev/null 2>&1; then
    source "$PIM_LIB/cam_recovery.sh"
fi

# gstApp 재생 지연의 정본은 cam_start_policy.sh 하나다. 이 라이브러리가 직접
# source 하는 이유는 두 가지다. 첫째, 지연을 실제로 해석하는 경로(아래
# cam_runtime_app_delay, 그것을 부르는 cam_start_gstapp 과 cam_liveness 틱,
# start_cam.sh 의 executor 분기)는 어느 것도 정책 파일을 따로 읽지 않는다.
#
# 환경 오염을 막는 것은 바로 아래 unset 이다 — source 가 무조건이라는 사실이 아니다.
# 정책 파일이 없거나 읽히지 않으면 source 는 치명적이지 않게 실패하고 실행이 계속되므로,
# 지우지 않으면 환경에서 물려받은 값이 그대로 정책이 되어 rc 0 으로 -d 에 실린다
# (트리뷰널 A-R1-001 이 파일만 지운 트리에서 delay=777 로 실증했다). 지운 뒤에는 값이
# 없는 상태가 되고, 아래 cam_runtime_app_delay 가 맨 정수인지 확인해 fail-closed 한다.
# 그 두 줄이 한 쌍으로 방어를 이룬다.
#
# unset 이 앞에 있으므로 source 를 "이미 설정돼 있으면 건너뜀" 으로 감싸도 조건이 참이
# 될 수 없어 동작은 같다 — A-R1-001 이 그 래퍼만 씌운 사본의 스위트 출력이 원본과
# 바이트 동일함을 보였다. 감싸지 않은 것은 참이 될 수 없는 조건을 둘 이유가 없어서이고,
# 방어를 그 무조건성에 걸고 있는 것이 아니다. 한쪽이 잉여로 보여 unset 을 지우는 쪽은
# 스위트가 잡는다.
unset CAM_APP_PLAY_DELAY_SEC_DEFAULT
source "$PIM_LIB/cam_start_policy.sh"

# 복구 액션은 20 단계 가까운 순차 부작용이고, 어느 단계에서 멈췄는지가 곧 원인이다.
# 이 파일은 지금까지 logger 호출이 하나도 없어서, 실패하면 상위가 남기는
# "startup transaction failed rc=1" 한 줄만 남았다. 단계 이름을 남긴다.
#
# 주의: logger -s 는 쓰지 않는다. stderr 로도 나가면 이 라이브러리를 source 하는
# 시험의 출력 판정을 오염시킨다. PIM_CAMERA_ACTION_LOG 가 있으면 파일로도 남긴다.
PIM_CAMERA_ACTION_TAG="${PIM_CAMERA_ACTION_TAG:-cam_recovery_actions}"

_cra_log() {
    local level=$1; shift
    logger -p "local0.$level" "[CAM][$PIM_CAMERA_ACTION_TAG] $*" 2>/dev/null
    [ -z "${PIM_CAMERA_ACTION_LOG:-}" ] || _cra_log_persist "$level" "$*"
    return 0
}

# 이슈 #141. journald 는 회전하므로 _cra_fail 이 남기는 단계 이름
# (unload_max9296, unbind_csi:32e40000.csi 등)이 사고 조사 시점에 이미 사라져 있다.
# 실측: 기동 경로 camera_hard_reset 실패 4건에 대해 이력에는 rc=1 만 남고 journal 의
# "step failed" 는 0건이었다. 이력 스키마는 (keys|sort)==[...] 로 정확 키 집합을
# 단정하므로 필드를 늘리면 배포된 보드의 기록이 무효가 된다 — 그래서 기록은 건드리지
# 않고 같은 진단을 디스크로도 보낸다.
#
# 이 함수는 어떤 경로로도 액션을 깨뜨리지 않는다. 호출자(_cra_log)가 return 0 고정이고
# 아래 모든 단계가 실패해도 조용히 포기한다.
_cra_log_persist() {
    local level=$1 line=$2 cap=${PIM_CAMERA_ACTION_LOG_MAX_BYTES:-262144} dir size tmp max_rec
    # 레코드 하나가 상한의 1/4 를 넘으면 **뒤를** 자른다. 앞을 남기는 이유는 식별
    # 접두사가 앞에 있기 때문이다 — reboot 거부 경로는 "reboot refused rc=... out="
    # 뒤에 임의 크기의 명령 출력을 싣는다(cam_action_reboot_fallback). 바이트 꼬리
    # 절삭에만 맡기면 그 접두사가 먼저 사라져, 이 로그가 보존하려던 사유가 라벨 없는
    # 꼬리만 남는다. PR #143 라운드 3 에서 Codex 가 P2 로 잡았다.
    #
    # 실측(수정 전): cap 2048 에 5000바이트 out= 레코드 하나 → 파일이 ZZZZ... 1024
    # 바이트가 되고 "reboot refused"·rc=1·epoch 접두사가 전부 소실됐다. 크기만 보는
    # 단정은 그 소실을 통과시킨다.
    #
    # 상한의 1/4 로 두면 절삭이 남기는 뒤 절반(cap/2) 안에 최신 레코드가 통째로 들어온다.
    # 이 보장은 길이를 **바이트**로 셀 때만 성립한다. UTF-8 로케일에서 ${#line} 은 문자
    # 수라, 한글 3000자 레코드가 1524바이트(> cap/2)로 남고 기존 내용 뒤에 붙으면 회전이
    # 다시 접두사를 잘랐다(실측). 함수 범위에서 C 로케일로 고정한다.
    local LC_ALL=C
    # cap 자체가 작으면 어떤 레코드 상한으로도 접두사를 지킬 수 없다 — 접두사(epoch+level,
    # 약 15B)와 절삭 표지("...[truncated NB]", 약 24B)가 레코드 **밖에서** 더해지므로
    # 오버헤드에 하한이 있다. 실측: cap 128 에 사전 120B → 회전 꼬리 64B 가 접두사를 버렸다.
    # 그래서 레코드가 아니라 cap 을 올린다(기본값 262144 에서는 닿지 않는 경로다).
    # cap 512 → max_rec 128, 128+15+24=167 ≤ 256(cap/2) 로 불변식이 성립한다.
    [ "$cap" -ge 512 ] 2>/dev/null || cap=512
    max_rec=$((cap / 4))
    if [ "${#line}" -gt "$max_rec" ]; then
        local orig=${#line} i
        line=${line:0:$max_rec}
        # 바이트 절삭이 멀티바이트 문자를 반으로 가르면 잘못된 UTF-8 이 남고, UTF-8
        # 로케일의 grep 은 파일 전체를 바이너리로 보고 줄을 보여주지 않는다(실측).
        # 끝의 연속 바이트(10xxxxxx)를 떼고, 이어서 리드 바이트(11xxxxxx) 하나를 뗀다.
        # 비 ASCII 를 개수로만 떼면 앞 문자의 리드 바이트가 남는 경우가 있다.
        for i in 1 2 3; do
            case ${line: -1} in [$'\x80'-$'\xbf']) line=${line%?} ;; *) break ;; esac
        done
        case ${line: -1} in [$'\xc0'-$'\xff']) line=${line%?} ;; esac
        line="$line...[truncated ${orig}B]"
    fi
    dir=${PIM_CAMERA_ACTION_LOG%/*}
    [ "$dir" = "$PIM_CAMERA_ACTION_LOG" ] || [ -d "$dir" ] || mkdir -p -- "$dir" 2>/dev/null || return 0
    # EPOCHSECONDS 는 bash 5.0+ 내장이라 fork 가 없다 (이 파일 :19 의 같은 근거).
    # 2>/dev/null 은 >> 보다 **앞**에 와야 한다. 뒤에 두면 경로가 디렉터리일 때
    # 셸이 내는 리다이렉션 실패 메시지("Is a directory")가 그대로 새어 나간다 —
    # 리다이렉션은 왼쪽부터 처리되므로 stderr 를 먼저 돌려야 그 메시지까지 잡힌다.
    # `|| return 0` 이 **필수**다. 이것이 없으면 호출자의 set -e 에서 실패한 printf 가
    # 뒤따르는 return 0 전에 셸을 종료시켜, 진단 영속화가 복구 액션을 깨뜨린다.
    # bash 의 errexit 면제는 "&&/|| 리스트의 마지막 연산자 뒤 명령"을 제외하므로
    # _cra_log 의 `[ -z ... ] || _cra_log_persist ...` 는 이 함수 안을 보호하지 않는다.
    # PR #143 에서 Codex 가 P2 로 잡았고, set -e 아래 단독 호출로 재현했다.
    printf '%s %s %s\n' "${EPOCHSECONDS:-0}" "$level" "$line" 2>/dev/null >> "$PIM_CAMERA_ACTION_LOG" || return 0
    # 상한은 **추가 후에** 적용한다. 추가 전만 검사하면 이 레코드가 상한을 넘기는 경우가
    # 걸러지지 않아 다음 메시지가 올 때까지 초과 상태로 방치된다. reboot 거부 경로는
    # 임의 크기의 명령 출력을 싣는다(cam_action_reboot_fallback 의 out=).
    # 실측: 2040바이트 파일 + 일반 레코드 1건 = 2076바이트(cap 2048), 빈 파일 +
    # 5000바이트 레코드 = 5040바이트. PR #143 에서 Codex 가 P2 로 잡았다.
    #
    # tail -c 는 첫 줄을 중간에서 자를 수 있는데 진단 로그에서는 허용한다 — 행 단위
    # 보존은 파일 전체를 읽어야 하고, 뒤를 남기므로 최신 레코드는 살아남는다.
    size=$(stat -c%s -- "$PIM_CAMERA_ACTION_LOG" 2>/dev/null) || return 0
    [ "${size:-0}" -gt "$cap" ] 2>/dev/null || return 0
    tmp="$PIM_CAMERA_ACTION_LOG.$$"
    if tail -c "$((cap / 2))" -- "$PIM_CAMERA_ACTION_LOG" 2>/dev/null > "$tmp"; then
        mv -f -- "$tmp" "$PIM_CAMERA_ACTION_LOG" 2>/dev/null || rm -f -- "$tmp" 2>/dev/null || :
    else
        rm -f -- "$tmp" 2>/dev/null || :
    fi
    return 0
}

# 실패한 단계 이름을 남기고 rc 를 그대로 돌려준다.
# 사용: <명령> || { _cra_fail <단계이름> $?; return $?; }
_cra_fail() {
    local step=$1 rc=$2
    PIM_CAMERA_FAILED_STEP="$step"
    _cra_log err "step failed: action=${PIM_CAMERA_CURRENT_ACTION:-?} step=$step rc=$rc"
    return "$rc"
}

# 런타임 JSON 은 atomic_publish 의 rename 이후 바뀌지 않는다. 보드에서 validate 한 번이
# 398ms 인데 부작용 명령마다 불리므로, 파일 정체(장치·inode·크기·mtime(ns))가 같으면
# 재검증을 건너뛴다. 정체가 조금이라도 다르면 반드시 다시 검증하므로, 돌던 중 문서가
# 바뀌는 경우를 놓치지 않는다. 캐시는 프로세스 로컬이다.
_CAM_RUNTIME_VALIDATED_KEY=""
cam_validate_runtime() {
    [ $# -eq 1 ] || return 64
    [ "$1" = "$PIM_CAMERA_RUNTIME_JSON" ] || return 64
    local key
    key=$(stat -c '%d:%i:%s:%y' "$1" 2>/dev/null) || key=""
    [ -n "$key" ] && [ "$key" = "$_CAM_RUNTIME_VALIDATED_KEY" ] && return 0
    python3 "$PIM_CAMERA_RUNTIME_VALIDATOR" validate --file "$1" >/dev/null 2>&1 || return 64
    _CAM_RUNTIME_VALIDATED_KEY="$key"
    return 0
}

# owner.json 은 lifecycle 이 바뀔 때만 갱신된다. 이 검증은 모든 부작용 명령 앞에서
# 불리는데(부팅 1회에 14번 관측), 매번 jq 를 띄우면 그것만 4초다. 파일 정체와 비교
# 입력이 그대로면 앞선 jq 결과를 재사용한다. 파일이 조금이라도 바뀌면 stat 이 달라져
# 반드시 다시 검증하므로 lifecycle 전이를 놓치지 않는다.
# 프로세스 생존(_cr_proc_start)은 캐시하지 않고 매번 확인한다 — "쓰기 직전에 owner 가
# 아직 살아있는가" 가 이 검증의 핵심이기 때문이다. 캐시는 프로세스 로컬이다.
# 키에는 캐시된 술어가 비교하는 입력을 빠짐없이 담는다: 파일 정체와 부팅 ID 뿐
# 아니라 export 된 owner 6필드 전부. 하나라도 빠지면 그 필드가 바뀌었을 때 warm
# cache 가 이전 판정을 돌려줘 비교가 건너뛰어진다.
_CR_EXECUTOR_CACHE_KEY=""
_CR_EXECUTOR_CACHE_VAL=""
cam_executor_assert_context() {
    local owner active boot fields pid start lifecycle actual skip_live=0 key stamp active_id
    [ "${PIM_CAMERA_STOP_EXECUTOR:-}" != 1 ] || skip_live=1
    boot=$(cat "$PIM_CAMERA_BOOT_ID_FILE" 2>/dev/null) || return 69
    stamp=$(stat -c '%d:%i:%s:%y' "$(_cr_owner_file)" 2>/dev/null) || stamp=""
    key=""
    [ -z "$stamp" ] || key="$stamp|$boot|$skip_live|${PIM_CAMERA_OWNER_BOOT_ID:-}|${PIM_CAMERA_OWNER_INVOCATION:-}|${PIM_CAMERA_OWNER_PID:-}|${PIM_CAMERA_OWNER_PROC_START_TIME:-}|${PIM_CAMERA_OWNER_TOKEN:-}|${PIM_CAMERA_OWNER_CREATED_AT:-}"
    if [ -n "$key" ] && [ "$key" = "$_CR_EXECUTOR_CACHE_KEY" ] && [ -n "$_CR_EXECUTOR_CACHE_VAL" ]; then
        fields=$_CR_EXECUTOR_CACHE_VAL
    else
        owner=$(_cr_owner_json) || return 69
        fields=$(_cr_owner_executor_snapshot "$owner" "$boot" "${PIM_CAMERA_OWNER_INVOCATION:-}" \
            "${PIM_CAMERA_OWNER_TOKEN:-}" "$skip_live") || return 69
        [ -n "$fields" ] || return 69
        _CR_EXECUTOR_CACHE_KEY=$key
        _CR_EXECUTOR_CACHE_VAL=$fields
    fi
    { IFS= read -r pid; IFS= read -r start; IFS= read -r lifecycle; } <<<"$fields"
    if [ "$skip_live" -eq 0 ]; then
        actual=$(_cr_proc_start "$pid")
        [ -n "$actual" ] && [ "$actual" = "$start" ] || return 69
    fi
    if [ "${PIM_CAMERA_STOP_EXECUTOR:-}" = 1 ]; then
        [ "$lifecycle" = STOPPING ] || return 69
        return 0
    fi
    if [ "${PIM_CAMERA_STARTUP_EXECUTOR:-}" = 1 ]; then
        [ "$lifecycle" = STARTING ] || return 69
        return 0
    fi
    [ "${PIM_CAMERA_EXECUTOR:-}" = 1 ] || return 69
    [ -n "${PIM_CAMERA_REQUEST_ID:-}" ] || return 69
    active=$(cat "$(_cr_active_file)" 2>/dev/null) || return 69
    # 부수 효과마다 불린다 (camera_hard_reset 은 27회). active 는 그동안 같은 바이트라
    # id 추출을 메모하면 jq 는 한 번만 뜬다 (이슈 #150). 메모가 빈 새 프로세스(start_cam)면 이
    # id 와 아래 레코드 가드의 jq 두 번의 답을 jq 한 번으로 미리 넣는다 (이슈 #168).
    _cr_jq_memo_has "$active" -r .id || _cr_active_guard_fold "$active"
    _cr_jq_memo active_id "$active" -r .id || active_id=""
    [ "$active_id" = "$PIM_CAMERA_REQUEST_ID" ] || return 69
    _cr_record_owner_ready "$active" RECOVERING APPLYING_CONFIG || return 69
}

cam_side_effect_guard() {
    cam_executor_assert_context || return 69
    [ "${PIM_CAMERA_STOP_EXECUTOR:-}" != 1 ] || return 0
    cam_validate_runtime "$1"
}

cam_effect() {
    local runtime=$1
    shift
    cam_side_effect_guard "$runtime" || return $?
    "$@"
}

# app 이름과 app_delay 는 같은 문서의 이웃 필드인데 지금까지 각각 jq 를 띄웠다
# (cam_start_gstapp 이 delay, start_cam.sh 가 app). 한 번에 읽어 탭으로 돌려준다.
#
# 판정(capture 오버라이드 → streamApp 별칭 → allowlist, delay 의 숫자 검사)은 전부
# jq 안에서 끝낸다. 셸로 나오는 값이 gstApp / PIMCAM / 빈 문자열, 그리고 숫자열 /
# 빈 문자열로 한정되므로 프레이밍이 값의 내용에 흔들리지 않는다. 이 제약이 필요한
# 이유는 .VHL_CAM.app 에 런타임 검증기(camera_runtime_config.py)가 아무 제약도
# 걸지 않아 개행·탭이 든 값이 설정으로 들어올 수 있기 때문이다 — 셸에서 필드를
# 재조립하면 그런 값이 잘려 allowlist 를 통과한다.
# 런타임 문서 한 번 읽기 (이슈 #168). 액션 하나가 같은 런타임 문서를 jq 로 네 번 읽었다 —
# 앱(_cam_runtime_app_into), 녹화 임시 경로·차량 이름(cam_cleanup_recording_orphans),
# 시작 지연(cam_runtime_app_delay). 처음 읽을 때 jq 한 번으로 넷을 구해 문서 경로·파일 정체
# (stat)·기본 지연 정책을 키로 둔다. 키가 다르면(문서 교체, 정책 변경) 다시 읽는다.
# 값은 각 함수의 jq 가 내던 것과 같다 — 앱 선택·지연 식은 cam_runtime_app·cam_runtime_app_delay 와
# 같은 식을 옮겨 적은 것이고(그 둘은 혼자 떼어 쓰이므로 이 파일의 변수에 기대지 않는다),
# jq_memo_test 가 셋의 결과를 대조한다. 문서가 하나이고 값이 줄 하나로 그대로 옮겨질 때만
# 둔다(임시 경로·차량 이름은 개행·NUL 없는 문자열이거나 없음/null/false). 아니면 각 함수가
# 예전처럼 jq 를 띄운다 — 못 둔 것도 같은 키로 기억해, 그 파일에서 다시 시도하지 않는다.
# $(...) 로 불리는 함수도 부모가 둔 값을 읽는다(서브셸이 물려받는다).
_CAM_RUNTIME_DOC_KEY=""
_CAM_RUNTIME_DOC_OK=0
_CAM_RUNTIME_DOC=()
_CAM_RUNTIME_DOC_FILTER='if length != 1 then "-" else .[0]
    | (.VHL_CAM.app // "gstApp") as $a
    | ((.VHL_CAM.capture.enable // false) | tostring) as $c
    | (if $c == "true" then "gstApp" elif $a == "streamApp" then "PIMCAM" else $a end) as $app
    | ((.VHL_CAM.app_delay // $default_delay) | tostring) as $d
    | (if ($d | test("^[0-9]+$")) then $d else "" end) as $delay
    | [ .VHL_CAM.tmp_path, .VHL_CAM.vhl_name ] as $paths
    | if ($delay | explode | all(. != 0 and . != 10))
         and all($paths[]; . == null or . == false or (type == "string" and (explode | all(. != 0 and . != 10))))
      then "ok",
           "+" + (if $app == "gstApp" or $app == "PIMCAM" then $app else "" end),
           "+" + $delay,
           ($paths[] | "+" + (if type == "string" then . else "" end))
      else "-" end
  end'
_cam_runtime_doc() {
    local _crd_runtime=$1 _crd_stamp _crd_key _crd_out _crd_lines=()
    _crd_stamp=$(stat -c '%d:%i:%s:%y' "$_crd_runtime" 2>/dev/null) || return 1
    _crd_key="$_crd_runtime|$_crd_stamp|${CAM_APP_PLAY_DELAY_SEC_DEFAULT-}"
    if [ "$_crd_key" = "$_CAM_RUNTIME_DOC_KEY" ]; then [ "$_CAM_RUNTIME_DOC_OK" = 1 ]; return $?; fi
    [[ ${CAM_APP_PLAY_DELAY_SEC_DEFAULT-} =~ ^[0-9]+$ ]] || return 1
    _CAM_RUNTIME_DOC_KEY=$_crd_key; _CAM_RUNTIME_DOC_OK=0; _CAM_RUNTIME_DOC=()
    _crd_out=$(jq -rs --argjson default_delay "$CAM_APP_PLAY_DELAY_SEC_DEFAULT" "$_CAM_RUNTIME_DOC_FILTER" "$_crd_runtime" 2>/dev/null) || return 1
    mapfile -t _crd_lines <<<"$_crd_out"
    [ "${#_crd_lines[@]}" -eq 5 ] && [ "${_crd_lines[0]}" = ok ] || return 1
    _CAM_RUNTIME_DOC=("${_crd_lines[1]#+}" "${_crd_lines[2]#+}" "${_crd_lines[3]#+}" "${_crd_lines[4]#+}")
    _CAM_RUNTIME_DOC_OK=1
}
cam_runtime_app_delay() {
    local runtime=$1 app delay fields stamp
    # 정책이 로드되지 않았으면 여기서 닫는다. 빈 값이나 정수가 아닌 값을 --argjson 에
    # 넘기면 jq 가 usage 텍스트만 남겨 원인이 보이지 않고, 무엇보다 환경에서 온 값을
    # 정책으로 쓰게 된다. 위 unset 과 이 검사가 한 쌍이다.
    if [[ ! ${CAM_APP_PLAY_DELAY_SEC_DEFAULT-} =~ ^[0-9]+$ ]]; then
        _cra_log err "app play delay policy unavailable: cam_start_policy.sh did not define a bare integer"
        return 64
    fi
    # 액션이 런타임 문서를 이미 읽어 두었으면(_cam_runtime_doc, 이슈 #168) 그 값을 쓴다. 키는
    # _cam_runtime_doc 와 같은 식으로 다시 만들어 비교하고, 직접 읽지는 않는다 — 이 함수는 혼자
    # 떼어 쓰이므로(startup_timing_policy_test) 둔 값이 없으면 예전 jq 그대로다.
    if [ "${_CAM_RUNTIME_DOC_OK:-0}" = 1 ] && stamp=$(stat -c '%d:%i:%s:%y' "$runtime" 2>/dev/null) \
        && [ "$runtime|$stamp|$CAM_APP_PLAY_DELAY_SEC_DEFAULT" = "${_CAM_RUNTIME_DOC_KEY:-}" ]; then
        app=${_CAM_RUNTIME_DOC[0]}; delay=${_CAM_RUNTIME_DOC[1]}
    else
    fields=$(jq -r --argjson default_delay "$CAM_APP_PLAY_DELAY_SEC_DEFAULT" '
        (.VHL_CAM.app // "gstApp") as $a
        | ((.VHL_CAM.capture.enable // false) | tostring) as $c
        | (if $c == "true" then "gstApp" elif $a == "streamApp" then "PIMCAM" else $a end) as $app
        | ((.VHL_CAM.app_delay // $default_delay) | tostring) as $d
        | [ (if $app == "gstApp" or $app == "PIMCAM" then $app else "" end),
            (if ($d | test("^[0-9]+$")) then $d else "" end) ] | join("\n")' "$runtime") || return 64
    { IFS= read -r app; IFS= read -r delay; } <<<"$fields"
    fi
    [ -n "$app" ] || return 64
    [[ $delay =~ ^[0-9]+$ ]] || return 64
    printf '%s\t%s\n' "$app" "$delay"
}
# 앱 선택 규칙을 전부 jq 안에서 끝낸다 (근거는 cam_runtime_app_delay 주석 참고).
#
# 파일 정체 메모이즈는 두지 않는다. 호출부가 전부 app=$(cam_runtime_app …) 형태라
# 캐시를 담는 전역이 서브셸과 함께 사라져 재사용이 성립하지 않는다 — cam_validate_runtime
# 이나 cam_executor_assert_context 처럼 명령 자체로 불리는 경우에만 캐시가 산다.
# 이 함수에서 실제로 아낀 것은 jq 2회를 1회로 줄인 것이다.
cam_runtime_app() {
    local runtime=$1 app
    app=$(jq -r '
        (.VHL_CAM.app // "gstApp") as $a
        | ((.VHL_CAM.capture.enable // false) | tostring) as $c
        | (if $c == "true" then "gstApp" elif $a == "streamApp" then "PIMCAM" else $a end) as $app
        | if $app == "gstApp" or $app == "PIMCAM" then $app else "" end' "$runtime") || return 64
    [ -n "$app" ] || return 64
    printf '%s\n' "$app"
}
# 결과를 변수로 받는 판 (이슈 #150). cam_runtime_app 은 $(...) 로만 불려 캐시가 서브셸과
# 함께 사라졌다(위 주석). 여기서는 런타임 문서의 파일 정체(stat)를 키로 값을 프로세스 안에
# 둔다 — cam_validate_runtime 과 같은 키이고, atomic rename 이면 inode 가 바뀌어 다시
# 읽는다. 내부 변수에 접두사를 붙인 것은 printf -v 가 호출부의 같은 이름(app)이 아니라
# 이 함수의 local 에 쓰는 것을 막기 위해서다.
_CAM_RUNTIME_APP_KEY=""
_CAM_RUNTIME_APP_VAL=""
_cam_runtime_app_into() {
    local _cra_var=$1 _cra_runtime=$2 _cra_stamp _cra_app
    _cra_stamp=$(stat -c '%d:%i:%s:%y' "$_cra_runtime" 2>/dev/null) || _cra_stamp=""
    if [ -n "$_cra_stamp" ] && [ "$_cra_runtime|$_cra_stamp" = "$_CAM_RUNTIME_APP_KEY" ] && [ -n "$_CAM_RUNTIME_APP_VAL" ]; then
        printf -v "$_cra_var" '%s' "$_CAM_RUNTIME_APP_VAL"
        return 0
    fi
    if _cam_runtime_doc "$_cra_runtime"; then
        _cra_app=${_CAM_RUNTIME_DOC[0]}
        [ -n "$_cra_app" ] || return 64
    else
        _cra_app=$(cam_runtime_app "$_cra_runtime") || return $?
    fi
    if [ -n "$_cra_stamp" ]; then
        _CAM_RUNTIME_APP_KEY="$_cra_runtime|$_cra_stamp"
        _CAM_RUNTIME_APP_VAL=$_cra_app
    fi
    printf -v "$_cra_var" '%s' "$_cra_app"
}

cam_cleanup_recording_orphans() {
    local runtime=$1 dir canonical vehicle started normalized prefix f marker=${PIM_CAMERA_SESSION_TIME_FILE:-/tmp/start_video_time_chk}
    if _cam_runtime_doc "$runtime"; then
        dir=${_CAM_RUNTIME_DOC[2]}; vehicle=${_CAM_RUNTIME_DOC[3]}
    else
        dir=$(jq -r '.VHL_CAM.tmp_path // empty' "$runtime") || return 64
        vehicle=$(jq -r '.VHL_CAM.vhl_name // empty' "$runtime") || return 64
    fi
    [[ $dir = /* && $dir != / && $dir != *'..'* && $vehicle =~ ^[A-Za-z0-9_-]+$ ]] || return 64
    [ -L "$dir" ] && return 64
    canonical=$(readlink -f -- "$dir" 2>/dev/null) || return 64
    [ "$canonical" = "$dir" ] && [ "$canonical" != / ] || return 64
    [ -r "$marker" ] || return 0
    IFS= read -r started < "$marker" || return 0
    case "$started" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]\ [0-9][0-9]:[0-9][0-9]:[0-9][0-9]) normalized=$started ;;
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\ [0-9][0-9]:[0-9][0-9]:[0-9][0-9]) normalized=$started ;;
        *) return 0 ;;
    esac
    [ -d "$dir" ] || return 0
    prefix="$vehicle"_$(date -d "$normalized" '+%Y%m%d_%H%M' 2>/dev/null) || return 0
    shopt -s nullglob
    for f in "$dir/$prefix"*.mp4 "$dir/$prefix"*.ts "$dir/$prefix"*.srt "$dir/$prefix"*-vib.bin "$dir/$prefix"*.mp4.part "$dir/$prefix"*.ts.part "$dir/$prefix"*.srt.part; do
        [ -f "$f" ] || continue
        cam_effect "$runtime" rm -f -- "$f" || { shopt -u nullglob; return $?; }
    done
    shopt -u nullglob
}

cam_cleanup_shm_overflow() {
    local runtime=$1 shm_dir usage crit_pct f path
    shm_dir=${PIM_CAMERA_SHM_DIR:-/dev/shm}
    crit_pct=${SHM_CRIT_PCT:-70}
    usage=$(df -P "$shm_dir" 2>/dev/null | awk 'NR==2 {gsub(/%/,"",$5); print $5}')
    [[ $usage =~ ^[0-9]+$ ]] && [ "$usage" -ge "$crit_pct" ] || return 0
    shopt -s nullglob
    for path in "$shm_dir"/*; do
        [ -f "$path" ] || continue
        f=${path##*/}
        case "$f" in sd_mount_flag|sd_write_disabled) continue;; esac
        cam_effect "$runtime" rm -f "$path" || { shopt -u nullglob; return $?; }
        usage=$(df -P "$shm_dir" 2>/dev/null | awk 'NR==2 {gsub(/%/,"",$5); print $5}')
        [[ $usage =~ ^[0-9]+$ ]] && [ "$usage" -ge "$crit_pct" ] || break
    done
    shopt -u nullglob
}

cam_bg_checker_path() { printf '%s\n' "${PIM_CAMERA_BG_CHECKER:-$PIM_BIN/BG_Check_for_pim.sh}"; }
cam_process_start_time() {
    local stat tail
    # A builtin read instead of $(cat ...): this runs inside the periodic monitor
    # loop for every candidate, so a fork per call is a per-tick cost.  -d ''
    # reads to EOF rather than to the first newline, because comm may itself
    # contain one and that would otherwise turn a valid start time into an
    # inspection error.  read reports failure on the unterminated line /proc
    # returns after assigning it, so emptiness - not its status - is the test;
    # an unopenable or empty file is rejected exactly as before.  The explicit
    # `|| :` matters: with no NUL to find, read always reports failure, which
    # under `set -e` would kill a caller that invokes this helper directly.
    stat=
    { IFS= read -r -d '' stat < "$1"; } 2>/dev/null || :
    [ -n "$stat" ] || return 2
    tail=${stat##*) }
    set -- $tail
    [ "$#" -ge 20 ] || return 2
    [[ ${20} =~ ^[0-9]+$ ]] || return 2
    printf '%s\n' "${20}"
}
cam_bg_argv_matches() {
    local cmdline=$1 bg=$2 arg args=()
    [ -r "$cmdline" ] || return 2
    while IFS= read -r -d '' arg; do args+=("$arg"); done 2>/dev/null < "$cmdline" || return 2
    [ "${#args[@]}" -eq 2 ] && [ "${args[0]:-}" = "$bg" ] && [[ ${args[1]:-} =~ ^[0-9]+$ ]] && return 0
    [ "${#args[@]}" -eq 3 ] && [ "${args[0]:-}" = /bin/bash ] && [ "${args[1]:-}" = "$bg" ] && [[ ${args[2]:-} =~ ^[0-9]+$ ]]
}
cam_bg_checker_records() {
    local bg=$1 root=${PIM_CAMERA_PROCESS_ROOT:-/proc} cmdline stat pid start rc
    [ -e "$root/.inspect_error" ] && return 2
    for cmdline in "${PIM_CAMERA_PROCESS_ROOT:-/proc}"/[0-9]*/cmdline; do
        rc=0; cam_bg_argv_matches "$cmdline" "$bg" || rc=$?
        [ "$rc" -eq 0 ] || {
            [ "$rc" -eq 1 ] && continue
            # /proc entries can vanish after enumeration. A live but unreadable
            # process is still an inspection error, not an absent candidate.
            [ -e "${cmdline%/cmdline}" ] || continue
            return "$rc"
        }
        pid=${cmdline%/cmdline}; pid=${pid##*/}
        stat=${cmdline%/cmdline}/stat
        start=$(cam_process_start_time "$stat") || {
            rc=$?
            [ -e "${cmdline%/cmdline}" ] || continue
            return "$rc"
        }
        printf '%s %s\n' "$pid" "$start"
    done
}
cam_bg_checker_present() {
    local records rc
    records=$(cam_bg_checker_records "$1"); rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    # The first matched "pid start" line, for a caller in this shell that wants to
    # re-check that one process next time instead of scanning (_cl_bg_tick, #286).
    # The answer itself is unchanged.
    # shellcheck disable=SC2034  # read by _cl_bg_tick in cam_liveness.sh
    CAM_BG_CHECKER_FIRST_RECORD=${records%%$'\n'*}
    [ -n "$records" ]
}
cam_process_present() {
    local runtime=$1 kind=$2 app bg
    case "$kind" in
        app) _cam_runtime_app_into app "$runtime" || return $?; pgrep -x "$app" >/dev/null 2>&1 ;;
        gstapp) pgrep -x gstApp >/dev/null 2>&1 ;;
        pimcam) pgrep -x PIMCAM >/dev/null 2>&1 ;;
        bg) bg=$(cam_bg_checker_path); cam_bg_checker_present "$bg" ;;
        ord|vcm) pgrep -x "$kind" >/dev/null 2>&1 ;;
        *) return 64 ;;
    esac
}

cam_ord_service_status() {
    local status rc
    if status=$("$PIM_CAMERA_SYSTEMCTL" is-active ord-operate.service 2>/dev/null); then rc=0; else rc=$?; fi
    [ "$rc" -eq 0 ] && [ "$status" = active ] && return 0
    case "$status" in inactive|failed) return 1;; esac
    return 2
}

cam_ord_service_ready() {
    local rc invocation marker ready
    rc=0; cam_ord_service_status || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    if invocation=$("$PIM_CAMERA_SYSTEMCTL" show ord-operate.service --property=InvocationID --value 2>/dev/null); then rc=0; else rc=$?; fi
    [ "$rc" -eq 0 ] || return 2
    [[ $invocation =~ ^[0-9a-f]{32}$ ]] || return 1
    ready="$PIM_CAMERA_RUN_DIR/ord-ready"
    [ -f "$ready" ] && [ ! -L "$ready" ] || return 1
    marker=$(cat -- "$ready" 2>/dev/null) || return 2
    [[ $marker =~ ^[0-9a-f]{32}$ ]] || return 1
    [ "$marker" = "$invocation" ]
}

cam_wait_ord_ready() {
    local runtime=$1 timeout=${PIM_CAMERA_READY_TIMEOUT_SEC:-5} i=0 rc
    [[ $timeout =~ ^[0-9]+$ ]] || timeout=5
    while :; do
        cam_side_effect_guard "$runtime" || return $?
        rc=0; cam_ord_service_ready || rc=$?
        [ "$rc" -eq 0 ] && return 0
        [ "$rc" -eq 1 ] || return "$rc"
        [ "$i" -ge "$timeout" ] && return 1
        sleep 1
        i=$((i + 1))
    done
}

cam_signal_process() {
    local runtime=$1 signal=$2 kind=$3 app bg records=${4:-}
    case "$kind" in
        app) _cam_runtime_app_into app "$runtime" || return $?; cam_effect "$runtime" pkill "$signal" -x "$app" ;;
        gstapp) cam_effect "$runtime" pkill "$signal" -x gstApp ;;
        pimcam) cam_effect "$runtime" pkill "$signal" -x PIMCAM ;;
        bg)
            local records pid start current cmdline
            bg=$(cam_bg_checker_path)
            [ -n "$records" ] || records=$(cam_bg_checker_records "$bg") || return $?
            [ -n "$records" ] || return 1
            while read -r pid start; do
                cmdline="${PIM_CAMERA_PROCESS_ROOT:-/proc}/$pid/cmdline"
                cam_bg_argv_matches "$cmdline" "$bg" || continue
                current=$(cam_process_start_time "${PIM_CAMERA_PROCESS_ROOT:-/proc}/$pid/stat") || return $?
                [ "$current" = "$start" ] || continue
                cam_effect "$runtime" kill "$signal" "$pid" || return $?
            done <<< "$records"
            ;;
        ord|vcm) cam_effect "$runtime" pkill "$signal" -x "$kind" ;;
        *) return 64 ;;
    esac
}
cam_signal_or_confirm_absent() {
    local runtime=$1 signal=$2 kind=$3 snapshot=${4:-} rc
    rc=0; cam_signal_process "$runtime" "$signal" "$kind" "$snapshot" || rc=$?
    [ "$rc" -eq 0 ] && return 0
    [ "$rc" -eq 1 ] || return "$rc"
    case "$kind" in app|gstapp|pimcam|ord|vcm) ;; *) return 1 ;; esac
    rc=0; cam_process_present "$runtime" "$kind" || rc=$?
    [ "$rc" -eq 1 ] && return 0
    [ "$rc" -eq 0 ] && return 1
    return "$rc"
}
cam_stop_process() {
    local runtime=$1 kind=$2 timeout default=5 i=0 rc snapshot=
    # gstApp 은 SIGTERM 뒤 EOS(3초)와 NULL 전환(3초)을 기다리므로 5초면 그 사이에 SIGKILL 이 간다(#210).
    # kind app 은 런타임 앱이라 streamApp 설정이면 PIMCAM 도 10초를 받는다. 같은 대기를 SIGKILL 뒤에도 쓴다.
    case "$kind" in app|gstapp) default=10 ;; esac
    timeout=${PIM_CAMERA_QUIESCE_TIMEOUT_SEC:-$default}
    [[ $timeout =~ ^[0-9]+$ ]] || timeout=$default
    rc=0; cam_process_present "$runtime" "$kind" || rc=$?
    [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] && return 0; return "$rc"; }
    [ "$kind" != bg ] || snapshot=$(cam_bg_checker_records "$(cam_bg_checker_path)") || return $?
    cam_signal_or_confirm_absent "$runtime" -TERM "$kind" "$snapshot" || return $?
    while :; do
        rc=0; cam_process_present "$runtime" "$kind" || rc=$?
        [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] && break; return "$rc"; }
        [ "$i" -ge "$timeout" ] && break
        sleep 1; i=$((i + 1))
    done
    rc=0; cam_process_present "$runtime" "$kind" || rc=$?
    [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] && return 0; return "$rc"; }
    cam_signal_or_confirm_absent "$runtime" -KILL "$kind" "$snapshot" || return $?
    i=0
    while :; do
        rc=0; cam_process_present "$runtime" "$kind" || rc=$?
        [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] && return 0; return "$rc"; }
        [ "$i" -ge "$timeout" ] && return 1
        sleep 1; i=$((i + 1))
    done
}
# 부재 확인.  rc 0 은 PRESENT 이므로 여기서는 실패다 (cam_process_present 규약).
# cam_quiesce_gstapp 의 마지막 확인과 gstapp_stop 요청의 완료 검증이 같은 조건을
# 봐야 하므로 한 곳에 둔다.
cam_verify_gstapp_absent() {
    local runtime=$1 kind rc
    for kind in app bg; do rc=0; cam_process_present "$runtime" "$kind" || rc=$?; [ "$rc" -eq 1 ] || { [ "$rc" -eq 0 ] && return 1; return "$rc"; }; done
}

cam_quiesce_gstapp() {
    local runtime=$1
    cam_stop_process "$runtime" app || return $?
    cam_stop_process "$runtime" bg || return $?
    cam_verify_gstapp_absent "$runtime"
}

cam_quiesce_consumers() {
    local runtime=$1 kind rc
    cam_quiesce_gstapp "$runtime" || return $?
    cam_stop_ord "$runtime" || return $?
    cam_stop_process "$runtime" vcm || return $?
    for kind in app bg ord vcm; do
        rc=0; cam_process_present "$runtime" "$kind" || rc=$?
        [ "$rc" -eq 1 ] || { [ "$rc" -eq 0 ] && return 1; return "$rc"; }
    done
}

cam_initial_module_load() {
    local runtime=$1
    _cr_timing modload_begin
    cam_validate_runtime "$runtime" || return 64
    _cr_timing modload_validated
    cam_effect "$runtime" modprobe max9296 || return $?
    _cr_timing modprobe_max9296
    cam_effect "$runtime" modprobe imx8-media-dev || return $?
    _cr_timing modprobe_imx8
    [ -e "$PIM_CAMERA_DEVICE_ROOT/video3" ] && [ -e "$PIM_CAMERA_DEVICE_ROOT/video4" ] || return 1
}

cam_start_gstapp() {
    local runtime=$1 delay bg app info
    _cr_timing gstapp_enter
    info=$(cam_runtime_app_delay "$runtime") || return 64
    IFS=$'\t' read -r app delay <<<"$info"
    bg=$(cam_bg_checker_path) || return $?
    cam_side_effect_guard "$runtime" || return $?
    # 이전 인스턴스가 쓴 세션 값이 남으면 파일 검사가 갓 뜬 앱을 이미 첫 조각을 연 것으로 본다(#190).
    # 지우지 못해도 기동은 막지 않는다.
    rm -f -- "${PIM_CAMERA_SESSION_FILE:-/tmp/start_video_session_chk}" 2>/dev/null || :
    # 이전 인스턴스의 시작 마커가 남으면 BG 점검이 아직 prepare 중인 새 앱을 재생 중으로 본다(#213).
    # 고아 정리(cam_cleanup_recording_orphans)는 기동 전에 마커를 읽으므로 여기서 지워도 된다.
    rm -f -- "${PIM_CAMERA_SESSION_TIME_FILE:-/tmp/start_video_time_chk}" 2>/dev/null || :
    PIM_CAMERA_EXECUTOR=1 \
    PIM_CAMERA_REQUEST_ID="$PIM_CAMERA_REQUEST_ID" \
    PIM_CAMERA_OWNER_BOOT_ID="$PIM_CAMERA_OWNER_BOOT_ID" \
    PIM_CAMERA_OWNER_INVOCATION="$PIM_CAMERA_OWNER_INVOCATION" \
    PIM_CAMERA_OWNER_PID="$PIM_CAMERA_OWNER_PID" \
    PIM_CAMERA_OWNER_PROC_START_TIME="$PIM_CAMERA_OWNER_PROC_START_TIME" \
    PIM_CAMERA_OWNER_TOKEN="$PIM_CAMERA_OWNER_TOKEN" \
    PIM_CAMERA_OWNER_CREATED_AT="$PIM_CAMERA_OWNER_CREATED_AT" \
    PIM_CAMERA_BG_CHECKER="$bg" \
    PIM_CAMERA_APP="$app" \
    "$PIM_CAMERA_START_CAM" "$delay"
}

cam_launch_consumer() {
    local runtime=$1 name=$2 path
    [ "$name" = vcm ] || return 64
    path=$(command -v "$name") || return 127
    (
        _cr_test_owner_rollover "launch_$name" || exit $?
        cam_side_effect_guard "$runtime" || exit $?
        exec "$path"
    ) &
}
cam_restart_ord() {
    local runtime=$1
    _cr_test_owner_rollover launch_ord || return 69
    cam_effect "$runtime" "$PIM_CAMERA_SYSTEMCTL" restart ord-operate.service || return $?
    cam_wait_ord_ready "$runtime"
}
cam_stop_ord() {
    local runtime=$1 rc=0
    cam_effect "$runtime" "$PIM_CAMERA_SYSTEMCTL" stop ord-operate.service || return $?
    cam_process_present "$runtime" ord || rc=$?
    case "$rc" in
        0) return 1 ;;
        1) return 0 ;;
        *) return "$rc" ;;
    esac
}
cam_restart_vcm() { cam_launch_consumer "$1" vcm; }

cam_verify_camera_ready() {
    local runtime=$1
    cam_side_effect_guard "$runtime" || return $?
    [ -e "$PIM_CAMERA_DEVICE_ROOT/video3" ] && [ -e "$PIM_CAMERA_DEVICE_ROOT/video4" ]
}

cam_verify_process_ready() {
    local runtime=$1 consumers=${2:-0} kind rc
    cam_side_effect_guard "$runtime" || return $?
    for kind in app bg; do
        rc=0; cam_process_present "$runtime" "$kind" || rc=$?
        [ "$rc" -eq 0 ] || return "$rc"
    done
    [ "$consumers" = 0 ] && return 0
    rc=0; cam_ord_service_ready || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    rc=0; cam_process_present "$runtime" vcm || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
}

cam_wait_process_ready() {
    local runtime=$1 consumers=${2:-0} timeout=${PIM_CAMERA_READY_TIMEOUT_SEC:-5} i=0 rc
    [[ $timeout =~ ^[0-9]+$ ]] || timeout=5
    while :; do
        rc=0; cam_verify_process_ready "$runtime" "$consumers" || rc=$?
        [ "$rc" -eq 0 ] && return 0
        [ "$rc" -eq 1 ] || return "$rc"
        [ "$i" -ge "$timeout" ] && return 1
        sleep 1
        i=$((i + 1))
    done
}

cam_action_gstapp_restart() {
    local runtime=$1
    cam_consumers_prequiesced || cam_quiesce_gstapp "$runtime" || return $?
    cam_cleanup_recording_orphans "$runtime" || return $?
    cam_cleanup_shm_overflow "$runtime" || return $?
    cam_start_gstapp "$runtime" || return $?
    cam_wait_process_ready "$runtime" 0
}

cam_module_loaded() {
    local module=${1//-/_} table matches rc
    table=$(lsmod); rc=$?
    [ "$rc" -eq 0 ] || return 2
    matches=$(awk -v module="$module" '$1 == module {print "loaded"}' <<< "$table"); rc=$?
    [ "$rc" -eq 0 ] || return 2
    [ -n "$matches" ] && return 0
    return 1
}
cam_unload_module() {
    local runtime=$1 module=$2 rc
    rc=0; cam_module_loaded "$module" || rc=$?
    [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] && return 0; return "$rc"; }
    cam_effect "$runtime" rmmod "$module"
}
cam_module_reload() {
    local runtime=$1
    cam_unload_module "$runtime" imx8-media-dev || return $?
    cam_unload_module "$runtime" max9296 || return $?
    sleep 0.2 || return $?
    cam_effect "$runtime" modprobe max9296 || return $?
    sleep 0.1 || return $?
    cam_effect "$runtime" modprobe imx8-media-dev
}

cam_action_module_reload() {
    local runtime=$1
    cam_consumers_prequiesced || cam_quiesce_consumers "$runtime" || return $?
    cam_module_reload "$runtime" || return $?
    cam_verify_camera_ready "$runtime" || return $?
    cam_start_gstapp "$runtime" || return $?
    cam_restart_vcm "$runtime" || return $?
    cam_restart_ord "$runtime" || return $?
    cam_wait_process_ready "$runtime" 1
}

cam_sysfs_write() {
    local runtime=$1 op=$2 file=$3 value=$4
    [ -w "$file" ] || return 0
    cam_side_effect_guard "$runtime" || return $?
    [ -z "${PIM_CAMERA_CALL_LOG:-}" ] || printf 'sysfs %s %s %s\n' "$op" "$value" "$file" >> "$PIM_CAMERA_CALL_LOG"
    printf '%s' "$value" > "$file"
}

# 커널은 그 드라이버에 붙어 있지 않은 장치의 unbind 를 거절한다. 하드 리셋이 중간에 실패한 뒤 다시
# 돌면 앞서 푼 장치가 그렇다(이슈 #276). 그래서 쓰기가 실패했는데 장치가 이 드라이버에도, 다른
# 드라이버에도 붙어 있지 않으면(장치 폴더에 driver 링크가 없으면) 이미 풀린 것으로 보고 넘어간다.
# 다른 드라이버(-ext 등)에 붙은 장치를 잘못된 드라이버 이름으로 풀려 한 경우는 예전처럼 멈춘다.
# 실패가 쓰기 보호(cam_side_effect_guard)에서 났을 수도 있으므로 보호를 한 번 더 확인하고, 거기서
# 실패하면 그 rc 로 멈춘다. 쓰기가 성공하는 보통 경로는 예전과 같다.
_cra_unbind() {
    local runtime=$1 drv=$2 dev=$3 rc
    cam_sysfs_write "$runtime" unbind "$drv/unbind" "$dev" && return 0
    rc=$?
    [ ! -e "$drv/$dev" ] || return "$rc"
    [ ! -e "$PIM_CAMERA_SYSFS_ROOT/bus/platform/devices/$dev/driver" ] || return "$rc"
    cam_side_effect_guard "$runtime" || return $?
    _cra_log notice "unbind skipped: $dev is not bound to any driver (write rc=$rc)"
    return 0
}

cam_action_camera_hard_reset() {
    local runtime=$1 root=$PIM_CAMERA_SYSFS_ROOT csi isi cap m2m d rc ext=
    # 외부 ISI 모듈(imx8_isi_ext)용 dtb 로 부팅했으면 ISI 노드의 첫 compatible 이 cantops,imx8mp-isi-ext 이고
    # 장치는 -ext 이름의 드라이버에만 붙는다(이슈 #287). 읽지 못하면 내장 드라이버 이름을 쓴다.
    { IFS= read -r -d '' ext < "$root/bus/platform/devices/32e00000.isi/of_node/compatible"; } 2>/dev/null || :
    case "$ext" in cantops,imx8mp-isi-ext) ext=-ext ;; *) ext= ;; esac
    csi="$root/bus/platform/drivers/mxc-mipi-csi2-sam"; isi="$root/bus/platform/drivers/mxc-isi$ext"
    cap="$root/bus/platform/drivers/isi-capture$ext"; m2m="$root/bus/platform/drivers/isi-m2m$ext"
    cam_consumers_prequiesced || cam_quiesce_consumers "$runtime" || { _cra_fail quiesce_consumers $?; return $?; }
    cam_unload_module "$runtime" imx8-media-dev || { _cra_fail unload_imx8_media_dev $?; return $?; }
    sleep 1 || return $?
    cam_unload_module "$runtime" max9296 || { _cra_fail unload_max9296 $?; return $?; }
    sleep 1 || return $?
    for d in 32e00000.isi:cap_device 32e02000.isi:cap_device; do _cra_unbind "$runtime" "$cap" "$d" || { _cra_fail "unbind_cap:$d" $?; return $?; }; done
    sleep 1 || return $?
    for d in 32e00000.isi:m2m_device; do _cra_unbind "$runtime" "$m2m" "$d" || { _cra_fail "unbind_m2m:$d" $?; return $?; }; done
    sleep 1 || return $?
    for d in 32e00000.isi 32e02000.isi; do _cra_unbind "$runtime" "$isi" "$d" || { _cra_fail "unbind_isi:$d" $?; return $?; }; done
    sleep 1 || return $?
    for d in 32e40000.csi 32e50000.csi; do _cra_unbind "$runtime" "$csi" "$d" || { _cra_fail "unbind_csi:$d" $?; return $?; }; done
    sleep 2 || return $?
    for d in 32e40000.csi 32e50000.csi; do cam_sysfs_write "$runtime" bind "$csi/bind" "$d" || { _cra_fail "bind_csi:$d" $?; return $?; }; done
    sleep 1 || return $?
    for d in 32e00000.isi 32e02000.isi; do cam_sysfs_write "$runtime" bind "$isi/bind" "$d" || { _cra_fail "bind_isi:$d" $?; return $?; }; done
    sleep 2 || return $?
    for d in 32e00000.isi:cap_device 32e02000.isi:cap_device; do [ -e "$cap/$d" ] || cam_sysfs_write "$runtime" bind "$cap/bind" "$d" || { _cra_fail "bind_cap:$d" $?; return $?; }; done
    for d in 32e00000.isi:m2m_device; do [ -e "$m2m/$d" ] || cam_sysfs_write "$runtime" bind "$m2m/bind" "$d" || { _cra_fail "bind_m2m:$d" $?; return $?; }; done
    sleep 1 || return $?
    cam_effect "$runtime" modprobe max9296 || { _cra_fail modprobe_max9296 $?; return $?; }
    sleep 3 || return $?
    cam_effect "$runtime" modprobe imx8-media-dev || { _cra_fail modprobe_imx8_media_dev $?; return $?; }
    sleep 5 || return $?
    cam_verify_camera_ready "$runtime" || { _cra_fail verify_camera_ready $?; return $?; }
    cam_start_gstapp "$runtime" || { _cra_fail start_gstapp $?; return $?; }
    cam_restart_vcm "$runtime" || { rc=$?; _cra_consumer_detail "" /usr/local/bin/vcm; _cra_fail restart_vcm "$rc"; return $?; }
    cam_restart_ord "$runtime" || { rc=$?; _cra_consumer_detail ord-operate.service /usr/local/bin/ord; _cra_fail restart_ord "$rc"; return $?; }
    cam_wait_process_ready "$runtime" 1 || { _cra_fail wait_process_ready $?; return $?; }
}

# 소비자 실패는 원인이 다른 유닛 로그로 흩어진다(예: ord-operate.service 의 203/EXEC).
# 실패한 그 자리에서 유닛 상태와 실행 파일 존재 여부를 함께 남긴다.
_cra_consumer_detail() {
    local unit=$1 binary=$2
    [ -z "$unit" ] || _cra_log err "  unit=$unit active=$($PIM_CAMERA_SYSTEMCTL is-active "$unit" 2>&1) result=$($PIM_CAMERA_SYSTEMCTL show -p Result --value "$unit" 2>&1)"
    [ -z "$binary" ] || _cra_log err "  binary=$binary $([ -x "$binary" ] && echo present || echo MISSING)"
    return 0
}

cam_action_reboot_fallback() {
    # reboot 는 /usr/sbin/reboot -> /bin/systemctl 심링크다. 즉 실제 호출은
    # `systemctl reboot` 이고, systemd 가 재부팅 트랜잭션을 거부하면 nonzero 로
    # 돌아온다. 그러면 최종 폴백이 침묵하고 보드가 깨진 상태로 남는다 — rc 숫자
    # 하나만 남아 "복구 실패"와 "재부팅 거부"가 구분되지 않았다 (이슈 #140).
    #
    # 성공 경로는 systemctl 이 0 을 즉시 돌려준 뒤 프로세스가 죽으므로 아래
    # 로그 줄에 도달하지 않는다. 거부될 때만 사유가 남는다.
    #
    # 출력을 받아 두는 것은 stdout 계약도 지킨다 — cam-recoveryctl 의 stdout 은
    # CAM_RECOVERY_RESULT 한 줄이어야 하는데 지금까지 reboot 의 출력이 그대로
    # 새어 나갈 수 있었다.
    #
    # 대입은 if 형태로 받는다. `out=$(...)` 단독은 set -e 에서 실패를 전파해
    # 거부 시 로그 줄에 도달하지 못한다 (이 파일 :297 과 같은 관용구).
    local runtime=$1 out rc
    if out=$(cam_effect "$runtime" reboot 2>&1); then rc=0; else rc=$?; fi
    [ "$rc" -eq 0 ] || _cra_log err "reboot refused rc=$rc out=${out:-<empty>}"
    return "$rc"
}

# 시작 검사·finish 실패 로그에 붙일 그 행동 칸의 마지막 요청과 상태. 실패 경로에서만 부른다.
_cra_counter_last() {
    local state
    state=$(cat "$(_cr_state_file)" 2>/dev/null) || { printf 'unreadable'; return 0; }
    jq -r --arg action "$1" '.actions[$action] | "\(.last_request_id)/\(.last_status)"' <<<"$state" 2>/dev/null \
        || printf 'unreadable'
}

cam_execute_action_step() {
    local action=$1 runtime=$2 rc finish_rc
    cam_executor_assert_context || { _cra_log err "action=$action aborted: executor context assert failed"; return 69; }
    cam_validate_runtime "$runtime" || { _cra_log err "action=$action aborted: runtime validate failed ($runtime)"; return 64; }
    # 시작 검사가 실패하면 아래 action begin 로그보다 앞에서 끝나 사유가 남지 않았다(이슈 #276).
    # 메운 state 는 시작 검사가 뒤에서 실패해도 이미 쓰였으므로, 메운 사실은 실패보다 먼저 남긴다.
    PIM_CAMERA_COUNTER_REPAIRED=
    rc=0
    cam_action_counter_begin "$action" "$PIM_CAMERA_REQUEST_ID" || rc=$?
    [ -z "$PIM_CAMERA_COUNTER_REPAIRED" ] \
        || _cra_log notice "action=$action counter repaired before begin: previous request $PIM_CAMERA_COUNTER_REPAIRED (its finish stopped between history and state)"
    if [ "$rc" -ne 0 ]; then
        _cra_log err "action=$action aborted: counter begin failed rc=$rc request=${PIM_CAMERA_REQUEST_ID:-?} counter_last=$(_cra_counter_last "$action")"
        return "$rc"
    fi
    PIM_CAMERA_CURRENT_ACTION="$action"
    PIM_CAMERA_FAILED_STEP=""
    _cra_log notice "action begin: $action request=${PIM_CAMERA_REQUEST_ID:-?}"
    case "$action" in
        gstapp_restart) cam_action_gstapp_restart "$runtime"; rc=$? ;;
        module_reload) cam_action_module_reload "$runtime"; rc=$? ;;
        camera_hard_reset) cam_action_camera_hard_reset "$runtime"; rc=$? ;;
        reboot_fallback) cam_action_reboot_fallback "$runtime"; rc=$? ;;
        *) return 64 ;;
    esac
    if [ "$rc" -eq 0 ]; then
        _cra_log notice "action ok: $action request=${PIM_CAMERA_REQUEST_ID:-?}"
        cam_action_counter_finish "$action" "$PIM_CAMERA_REQUEST_ID" SUCCEEDED 0; finish_rc=$?
    else
        _cra_log err "action FAILED: $action rc=$rc step=${PIM_CAMERA_FAILED_STEP:-<unnamed>} request=${PIM_CAMERA_REQUEST_ID:-?}"
        cam_action_counter_finish "$action" "$PIM_CAMERA_REQUEST_ID" FAILED "$rc"; finish_rc=$?
    fi
    if [ "$finish_rc" -ne 0 ]; then
        # finish 가 실패하면(어떤 rc 든) 지금까지는 말없이 돌려줬다. 그 가운데 history 를 쓴 뒤 state
        # 쓰기에서 끊긴 경우는 요청을 rc 없는 FAILED 로 남기고, 같은 부팅에서는 다음 요청 제출이 75 로
        # 막히며 liveness 의 75 는 로그를 남기지 않아, 사유가 남는 곳은 이 줄뿐이다(이슈 #297).
        _cra_log err "action=$action counter finish failed rc=$finish_rc request=${PIM_CAMERA_REQUEST_ID:-?} action_rc=$rc counter_last=$(_cra_counter_last "$action")"
        return "$finish_rc"
    fi
    return "$rc"
}

cam_executor_set_context() {
    local active owner
    active=$(cat "$(_cr_active_file)" 2>/dev/null) || return 69
    owner=$(_cr_owner_json) || return 69
    # _cr_owner_export_fields sets exactly these six names from one jq; this
    # function used to read them field by field, which is six spawns of a
    # process that measures ~307ms on the board.  cam_owner_create and
    # _coc_export_owner_context already use the helper for this direction;
    # cam_executor_assert_context is the read-back direction and uses a
    # different helper, _cr_owner_executor_snapshot, so it is not the precedent
    # for this.  The change also tightens the result: the field-by-field
    # reads never checked jq's exit status, so a malformed owner produced the
    # string "null" and rc 0 here, and only surfaced later as 69 from the
    # assert.  The helper validates the schema and returns 70, which this
    # propagates, so such an owner now fails here instead of downstream.
    _cr_owner_export_fields "$owner" || return $?
    PIM_CAMERA_EXECUTOR=1
    _cr_jq_memo PIM_CAMERA_REQUEST_ID "$active" -r .id || { PIM_CAMERA_REQUEST_ID=; return 69; }
    export PIM_CAMERA_EXECUTOR PIM_CAMERA_REQUEST_ID
}

cam_consumers_prequiesced() {
    local active
    [ "${PIM_CAMERA_CONSUMERS_QUIESCED:-}" = 1 ] || return 1
    cam_executor_assert_context || return $?
    active=$(cat "$(_cr_active_file)" 2>/dev/null) || return 69
    [ "$(jq -r .type <<<"$active")" = apply_config ] || return 69
    _cr_record_owner_ready "$active" APPLYING_CONFIG
}

cam_execute_recovery_request() {
    local runtime=$1 type=$2 source=$3 reason=$4 rc=0
    cam_validate_runtime "$runtime" || return 64
    _cr_request_type "$type" || return 64
    # 이 진입점은 gstapp_stop 을 지원하지 않는다.  아래 공통 성공 경로가 type 과 무관하게
    # cam_owner_set_lifecycle ACTIVE 를 하므로, 정지가 성공하면 DEGRADED owner 가 ACTIVE 로
    # 올라가 지속된 fault 기록이 지워지고 liveness 가 다시 켜진다.  정지는 하드웨어에 대해
    # 아무것도 증명하지 않으므로 그래서는 안 된다.  운영 경로
    # _coc_execute_recovery_active 는 진입 lifecycle 을 복원하므로 정지는 그쪽으로 간다.
    # 거부는 submit/claim 앞에 둔다 — case 안에서 돌려보내면 잡은 lease 와 RECOVERING
    # owner 가 남는다.
    [ "$type" != gstapp_stop ] || return 64
    cam_owner_assert || return 69
    cam_request_submit "$type" "$source" "$reason" >/dev/null || return $?
    cam_request_claim || return $?
    cam_owner_set_lifecycle RECOVERING || return $?
    cam_request_transition QUIESCING || return $?
    cam_request_transition RUNNING || return $?
    cam_executor_set_context || return $?
    case "$type" in
        gstapp_restart) cam_execute_action_step gstapp_restart "$runtime"; rc=$? ;;
        # gstapp_stop 은 위에서 거부되므로 여기 없다.  _cr_request_type 이 통과시키는
        # 나머지 type 은 전부 아래에 있으므로 이 case 는 여전히 빠짐없다 — *) 가 없는 것이
        # 조용한 SUCCEEDED 로 이어지지 않는다.
        # 운영 경로(_coc_execute_recovery_active)와 달리 이 진입점은 file_check_reboot 가 꺼져 있어도
        # 재부팅 승격을 건너뛰지 않는다. 이 함수를 부르는 곳은 시험뿐이다.
        module_reload)
            cam_execute_action_step module_reload "$runtime"; rc=$?
            if [ "$rc" -ne 0 ]; then cam_execute_action_step camera_hard_reset "$runtime"; rc=$?; fi
            if [ "$rc" -ne 0 ]; then cam_execute_action_step reboot_fallback "$runtime"; rc=$?; fi
            ;;
        camera_hard_reset)
            cam_execute_action_step camera_hard_reset "$runtime"; rc=$?
            if [ "$rc" -ne 0 ]; then cam_execute_action_step reboot_fallback "$runtime"; rc=$?; fi
            ;;
        reboot_fallback) cam_execute_action_step reboot_fallback "$runtime"; rc=$? ;;
        apply_config) rc=0 ;;
    esac
    if [ "$rc" -eq 0 ]; then
        cam_request_transition VERIFYING || return $?
        cam_request_finish SUCCEEDED 0 || return $?
        cam_owner_set_lifecycle ACTIVE || return $?
        return 0
    fi
    cam_request_transition FAILED || return $?
    cam_request_finish FAILED "$rc" || return $?
    cam_owner_set_lifecycle DEGRADED || return $?
    return "$rc"
}
