#!/usr/bin/env bash
# Transaction owner for cam-operate startup, apply-config, and queued recovery.

PIM_LIB="${PIM_LIB:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
PIM_BIN="${PIM_BIN:-$(cd "$PIM_LIB/../bin" && pwd)}"
PIM_CAMERA_SOURCE_ROOT="${PIM_CAMERA_SOURCE_ROOT:-/root/shared_v}"
PIM_CAMERA_RUNTIME_HELPER="${PIM_CAMERA_RUNTIME_HELPER:-$PIM_BIN/camera_runtime_config.py}"
PIM_CAMERA_CONTROL_WORK_DIR="${PIM_CAMERA_CONTROL_WORK_DIR:-$PIM_CAMERA_RUN_DIR/control}"

if ! declare -F cam_owner_assert >/dev/null 2>&1; then
    # shellcheck source=/dev/null
    source "$PIM_LIB/cam_recovery.sh"
fi
if ! declare -F cam_execute_action_step >/dev/null 2>&1; then
    # shellcheck source=/dev/null
    source "$PIM_LIB/cam_recovery_actions.sh"
fi

_coc_candidate_file() { printf '%s/candidate.json' "$PIM_CAMERA_CONTROL_WORK_DIR"; }
_coc_stage_result_file() { printf '%s/source.json' "$PIM_CAMERA_CONTROL_WORK_DIR"; }
_coc_plan_file() { printf '%s/plan.json' "$PIM_CAMERA_CONTROL_WORK_DIR"; }
_coc_projection_file() { printf '%s/projection.json' "$PIM_CAMERA_CONTROL_WORK_DIR"; }

_coc_boot_id() { cat "$PIM_CAMERA_BOOT_ID_FILE" 2>/dev/null; }
# 출처는 항상 owner.json 이다. env(PIM_CAMERA_OWNER_INVOCATION)로 대체하지
# 않는다 — env 는 자식에게 상속되므로 owner.json 이 사라지거나 세대가 바뀐 뒤에도
# 낡은 값이 남고, 그러면 owner 없이 상태를 쓰지 않아야 할 호출부가 성공한다.
# 파일 정체 메모이즈도 두지 않는다. 호출부가 전부 invocation=$(_coc_invocation_id)
# 형태라 캐시를 담는 전역이 서브셸과 함께 사라지고, 남는 것은 stat fork 뿐이다.
_coc_invocation_id() {
    jq -r .invocation_id "$(_cr_owner_file)" 2>/dev/null
}
_coc_runtime_dir() { dirname "$PIM_CAMERA_RUNTIME_JSON"; }

_coc_state_schema() {
    jq -e '
      type == "object" and .schema == 1 and
      (.last_boot_id | type == "string" and length > 0) and
      (.last_successful_hardware_projection | type == "object") and
      (.dirty | type == "boolean") and
      (.degraded_reason == null or (.degraded_reason | type == "string")) and
      (.degraded_target == null or (.degraded_target | type == "string")) and
      (.last_invocation_id | type == "string" and length > 0)
    ' >/dev/null 2>&1
}

_coc_state_default() {
    local boot invocation
    boot=$(_coc_boot_id) || return 70
    invocation=$(_coc_invocation_id 2>/dev/null || printf unknown)
    jq -cn --arg boot "$boot" --arg invocation "$invocation" \
      '{schema:1,last_boot_id:$boot,last_successful_hardware_projection:{},dirty:false,degraded_reason:null,degraded_target:null,last_invocation_id:$invocation}'
}

_coc_state_current() {
    local state
    state=$(cat "$(_cr_service_file)" 2>/dev/null) && _coc_state_schema <<<"$state" && { printf '%s\n' "$state"; return 0; }
    _coc_state_default
}

# canonical 추출과 스키마 검증을 한 번의 jq 로 합친다. select 는 조건이 참일 때
# 파이프 입력을 그대로 흘리므로, 검증 대상은 여전히 '추출된 canonical' 이다.
#
# 조건을 _coc_state_schema 와 공유하지 않고 이 변수에 따로 적는 이유:
# runtime_consumer_path_test.py 의 proven_helpers() 가 _coc_state_current 의
# 출처를 증명할 때 _coc_state_schema 를 quiet_validator 로 인정하는데, 그
# 정규식(:1018)이 그 함수 본문을 jq -e '<단일따옴표 리터럴>' >/dev/null 2>&1
# 형태로 못박는다. 따라서 변수화가 막히는 곳은 _coc_state_schema 하나뿐이다.
# 두 사본이 어긋나지 않는지는 state_schema_parity_test.py 가 기계적으로 본다.
#
# service-state 를 쓰는 곳(_coc_write_state, _coc_set_dirty, _coc_persist_success,
# cam_mark_degraded)은 모두 이 필터로 끝나는 jq 하나로 쓸 문서를 만든다 (이슈 #168:
# 예전에는 생성·병합 jq 와 이 필터의 jq 가 따로 떴다). 앞 단계의 결과는 tojson|fromjson
# 으로 한 번 왕복한다 — 예전에 그 결과를 텍스트로 찍고 이 필터가 다시 읽던 것과 같은 값이
# 되게(jq 1.7 의 nan 은 텍스트로 찍으면 null 이다). 필터는 큰따옴표 안에서 이 변수로
# 붙이고 jq 변수는 \$ 로 적는다. 이 변수는 최상위에서 한 번만 대입한다 — 비면 jq 1.6 은
# 빈 프로그램을 . 로 돌려 검증 없이 쓴다. 이것도 parity 테스트가 본다.
_COC_STATE_CANONICAL_FILTER='{schema,last_boot_id,last_successful_hardware_projection,dirty,degraded_reason,degraded_target,last_invocation_id} | select(type == "object" and .schema == 1 and (.last_boot_id | type == "string" and length > 0) and (.last_successful_hardware_projection | type == "object") and (.dirty | type == "boolean") and (.degraded_reason == null or (.degraded_reason | type == "string")) and (.degraded_target == null or (.degraded_target | type == "string")) and (.last_invocation_id | type == "string" and length > 0))'
_coc_write_state() {
    local state=$1 canonical
    canonical=$(jq -c "$_COC_STATE_CANONICAL_FILTER" <<<"$state") || return 70
    [ -n "$canonical" ] || return 70
    _cr_atomic_write "$(_cr_service_file)" "$canonical" || return 70
}

_coc_set_dirty() {
    local dirty=$1 state next boot invocation
    state=$(_coc_state_current) || return $?
    boot=$(_coc_boot_id) || return 70
    invocation=$(_coc_invocation_id) || return 69
    next=$(jq -c --arg boot "$boot" --arg invocation "$invocation" --argjson dirty "$dirty" \
      ".schema=1 | .last_boot_id=\$boot | .last_invocation_id=\$invocation | .dirty=\$dirty | tojson | fromjson | $_COC_STATE_CANONICAL_FILTER" <<<"$state") || return 70
    [ -n "$next" ] || return 70
    _cr_atomic_write "$(_cr_service_file)" "$next" || return 70
}

_coc_persist_success() {
    local projection=$1 state boot invocation
    boot=$(_coc_boot_id) || return 70
    invocation=$(_coc_invocation_id) || return 69
    state=$(jq -cn --arg boot "$boot" --arg invocation "$invocation" --argjson projection "$projection" \
      "{schema:1,last_boot_id:\$boot,last_successful_hardware_projection:\$projection,dirty:false,degraded_reason:null,degraded_target:null,last_invocation_id:\$invocation} | tojson | fromjson | $_COC_STATE_CANONICAL_FILTER") || return 70
    [ -n "$state" ] || return 70
    _cr_atomic_write "$(_cr_service_file)" "$state" || return 70
}

cam_stage_source_candidate() {
    local candidate=${1:-$(_coc_candidate_file)} result=${2:-$(_coc_stage_result_file)}
    mkdir -p "$PIM_CAMERA_CONTROL_WORK_DIR" || return 70
    rm -f "$candidate" "$result" "$(_coc_plan_file)" "$(_coc_projection_file)"
    local out stage_rc=0 reason filled
    out=$(python3 "$PIM_CAMERA_RUNTIME_HELPER" stage \
      --source-root "$PIM_CAMERA_SOURCE_ROOT" --candidate "$candidate" --result "$result" 2>&1) || stage_rc=$?
    if [ "$stage_rc" -ne 0 ]; then
        # usage 줄이 섞이지 않게 검사기의 "error: " 뒤 문장만, 한 줄·300자·제어 문자 제거로 남긴다.
        reason=$(printf '%s\n' "$out" | sed -n 's/^[^:]*: error: //p' | tail -n 1 | tr -d '\000-\037\177')
        # "error: " 줄 없이 죽은 경우(예: 트레이스백)에도 사유가 비지 않게 마지막 줄을 쓴다.
        [ -n "$reason" ] || reason=$(printf '%s\n' "$out" | sed '/^[[:space:]]*$/d' | tail -n 1 | tr -d '\000-\037\177')
        [ -n "$reason" ] || reason="stage failed rc=$stage_rc"
        PIM_CAMERA_ACTION_TAG=cam_operate_control _cra_log err "CONFIG_INVALID: ${reason:0:300}"
        return 64
    fi
    filled=$(printf '%s\n' "$out" | sed -n 's/^FILLED //p' | tail -n 1 | tr -d '\000-\037\177')
    if [ -n "$filled" ]; then
        local count=${filled%% *} paths=${filled#* }
        [ "${#paths}" -le 300 ] || paths="${paths:0:300}..."
        PIM_CAMERA_ACTION_TAG=cam_operate_control _cra_log notice "CONFIG_FILLED: $count source key(s) missing, filled from base defaults: $paths"
    fi
    return 0
}

_coc_publish_candidate() {
    [ "${FAIL_PUBLISH:-}" != 1 ] || return 70
    python3 "$PIM_CAMERA_RUNTIME_HELPER" publish \
      --candidate "$1" --runtime-dir "$(_coc_runtime_dir)" >/dev/null 2>&1 || return 70
}

_coc_projection() {
    local file=$1 output=${2:-$(_coc_projection_file)}
    python3 "$PIM_CAMERA_RUNTIME_HELPER" projection --file "$file" --output "$output" >/dev/null 2>&1 || return 64
    cat "$output"
}

_coc_plan_apply() {
    python3 "$PIM_CAMERA_RUNTIME_HELPER" plan \
      --current "$PIM_CAMERA_RUNTIME_JSON" --candidate "$1" --output "$(_coc_plan_file)" \
      >/dev/null 2>&1 || return 64
    cat "$(_coc_plan_file)"
}

# 계획 근거를 남긴다. 이게 없으면 상위 로그에 "transaction failed rc=1" 만 남고,
# 왜 그 액션이 선택됐는지는 service-state.json 을 직접 열어야 알 수 있었다.
# stdout 은 액션 이름 전용이므로(_coc 가 명령치환으로 읽는다) 반드시 logger 로만 남긴다.
_coc_plan_log() {
    # 이슈 #141 / PR #143 Codex P2: 여기서 PIM_CAMERA_ACTION_LOG 에 직접 추가하면
    # _cra_log_persist 를 우회해 절삭도 타임스탬프도 없고, printf 가 `||` 리스트의
    # 마지막 명령이라 호출자의 set -e 에서 종료까지 시킨다. 그리고 이 경로는 매 부팅
    # initial_module_load 를 기록하는(:140, :149) 가장 빈번한 producer 이므로, 우회가
    # 곧 상한 무력화를 뜻한다. 경계가 있는 writer 로 보낸다.
    #
    # 태그는 per-call 로 유지한다 — bash 에서 `VAR=x func` 는 함수 종료 후 남지 않는다(실측).
    PIM_CAMERA_ACTION_TAG=cam_operate_control _cra_log notice "plan: action=$1 reason=$2"
    return 0
}

cam_plan_startup_action() {
    local candidate=${1:-$(_coc_candidate_file)} previous=${2:-} boot projection prior_projection dirty
    boot=$(_coc_boot_id) || return 70
    projection=$(_coc_projection "$candidate") || return $?
    if [ -z "$previous" ]; then
        _coc_plan_log initial_module_load "no previous state"
        printf 'initial_module_load\n'
        return 0
    fi
    if ! _coc_state_schema <<<"$previous"; then
        _coc_plan_log camera_hard_reset "previous state schema invalid"
        printf 'camera_hard_reset\n'
        return 0
    fi
    [ "$(jq -r .last_boot_id <<<"$previous")" = "$boot" ] || { _coc_plan_log initial_module_load "boot_id changed"; printf 'initial_module_load\n'; return 0; }
    dirty=$(jq -r .dirty <<<"$previous")
    [ "$dirty" = false ] || { _coc_plan_log camera_hard_reset "dirty=$dirty (previous run left state degraded)"; printf 'camera_hard_reset\n'; return 0; }
    prior_projection=$(jq -c .last_successful_hardware_projection <<<"$previous") || { _coc_plan_log camera_hard_reset "prior projection unreadable"; printf 'camera_hard_reset\n'; return 0; }
    if jq -ne --argjson current "$projection" --argjson previous "$prior_projection" '$current == $previous' >/dev/null; then
        _coc_plan_log module_reload "projection unchanged"
        printf 'module_reload\n'
    else
        _coc_plan_log camera_hard_reset "projection changed from prior success"
        printf 'camera_hard_reset\n'
    fi
}

_coc_export_owner_context() {
    local owner
    owner=$(_cr_owner_json) || return 69
    _cr_owner_export_fields "$owner" || return 69
}

# 영상 앱을 먼저 띄운다. cam_restart_ord 는 cam_wait_ord_ready 로 ord 가 준비 마커를
# 쓸 때까지 기다리는데(보드 실측 2초), gstApp 은 ord 를 기다릴 이유가 없다.
# cam_restart_vcm 은 이미 백그라운드라 직렬 비용이 없다. 검증은 _coc_verify_all 의
# cam_wait_process_ready ... 1 이 넷을 모두 확인하므로, 대기를 없애는 게 아니라
# gstApp 뒤로 미루는 것이다.
_coc_start_all_consumers() {
    _cr_timing consumers_begin
    cam_start_gstapp "$PIM_CAMERA_RUNTIME_JSON" || return $?
    _cr_timing gstapp_started
    cam_restart_vcm "$PIM_CAMERA_RUNTIME_JSON" || return $?
    _cr_timing vcm_started
    cam_restart_ord "$PIM_CAMERA_RUNTIME_JSON"
    local rc=$?
    _cr_timing ord_started
    return "$rc"
}

_coc_verify_all() {
    cam_verify_camera_ready "$PIM_CAMERA_RUNTIME_JSON" || return $?
    cam_wait_process_ready "$PIM_CAMERA_RUNTIME_JSON" "${1:-1}"
}

cam_mark_degraded() {
    local reason=${1:-unknown} target=${2:-camera_health} dirty=${3:-true} state next boot invocation lifecycle
    state=$(_coc_state_current) || return $?
    boot=$(_coc_boot_id) || return 70
    invocation=$(_coc_invocation_id) || return 69
    next=$(jq -c --arg boot "$boot" --arg invocation "$invocation" --arg reason "$reason" --arg target "$target" --argjson dirty "$dirty" \
      ".schema=1 | .last_boot_id=\$boot | .last_invocation_id=\$invocation | .dirty=\$dirty | .degraded_reason=\$reason | .degraded_target=\$target | tojson | fromjson | $_COC_STATE_CANONICAL_FILTER" <<<"$state") || return 70
    [ -n "$next" ] || return 70
    _cr_atomic_write "$(_cr_service_file)" "$next" || return 70
    lifecycle=$(jq -r .lifecycle "$(_cr_owner_file)" 2>/dev/null) || return 69
    [ "$lifecycle" = DEGRADED ] || cam_owner_set_lifecycle DEGRADED
}

_coc_startup_fail() {
    local rc=$1 reason=$2 dirty=${3:-false} persist_rc
    cam_mark_degraded "$reason" camera_health "$dirty" >/dev/null 2>&1
    persist_rc=$?
    [ "$persist_rc" -eq 0 ] || return "$persist_rc"
    return "$rc"
}

_coc_begin_startup_action() {
    local action=$1 source_path source_mtime rc
    source_path=$(jq -r '.path | select(type == "string" and length > 0)' "$(_coc_stage_result_file)") || return 70
    source_mtime=$(jq -r '.mtime_ns | select(type == "number" and floor == . and . >= 0)' "$(_coc_stage_result_file)") || return 70
    cam_startup_request_reserve "$action" startup "same-boot daemon restart" "$source_path" "$source_mtime" >/dev/null || return $?
    cam_request_transition QUIESCING || return $?
    cam_request_transition RUNNING || return $?
    cam_executor_set_context || return $?
    cam_execute_action_step "$action" "$PIM_CAMERA_RUNTIME_JSON"
    rc=$?
    [ "$rc" -eq 0 ] || { _coc_fail_active "$rc" startup_action_failed camera_health true; return $?; }
}

cam_daemon_startup() {
    local pid=${1:-$$} previous='' candidate action projection rc countered=false
    _cr_timing startup_begin
    # cam_owner_create 가 owner.json 을 쓴 직후 _cr_owner_export_fields 로 6개 변수를
    # 이미 export 한다. 바로 뒤에서 _coc_export_owner_context 를 또 부르면 같은 파일을
    # 다시 읽어 같은 값을 넣을 뿐이다 (보드 실측 0.26초). 함수는 다른 호출자를 위해 남긴다.
    cam_owner_create "$pid" || return $?
    _cr_timing owner_created
    _cr_timing owner_exported
    cam_reconcile_interrupted || return $?
    _cr_timing reconciled
    if [ -f "$(_cr_service_file)" ]; then previous=$(cat "$(_cr_service_file)" 2>/dev/null || printf invalid); fi
    candidate=$(_coc_candidate_file)
    cam_stage_source_candidate "$candidate" "$(_coc_stage_result_file)" || { rc=$?; _coc_startup_fail "$rc" CONFIG_INVALID false; return $?; }
    _cr_timing staged
    action=$(cam_plan_startup_action "$candidate" "$previous") || { rc=$?; _coc_startup_fail "$rc" CONFIG_INVALID false; return $?; }
    _cr_timing "planned:$action"
    _coc_publish_candidate "$candidate" || { rc=$?; _coc_startup_fail "$rc" publish_failed false; return $?; }
    _cr_timing published
    _coc_set_dirty true || { rc=$?; _coc_startup_fail "$rc" state_write_failed true; return $?; }
    _cr_timing dirty_set
    PIM_CAMERA_STARTUP_EXECUTOR=1
    export PIM_CAMERA_STARTUP_EXECUTOR
    case "$action" in
        initial_module_load)
            cam_initial_module_load "$PIM_CAMERA_RUNTIME_JSON" && _coc_start_all_consumers
            rc=$?
            ;;
        module_reload|camera_hard_reset)
            unset PIM_CAMERA_STARTUP_EXECUTOR
            countered=true
            _coc_begin_startup_action "$action"
            rc=$?
            ;;
        *) rc=70 ;;
    esac
    if [ "$rc" -ne 0 ]; then
        unset PIM_CAMERA_STARTUP_EXECUTOR
        [ "$countered" = true ] && return "$rc"
        _coc_startup_fail "$rc" startup_action_failed true
        return $?
    fi
    if [ "$countered" = true ]; then cam_request_transition VERIFYING || return $?; fi
    _cr_timing action_done
    _coc_verify_all || { rc=$?; unset PIM_CAMERA_STARTUP_EXECUTOR; if [ "$countered" = true ]; then _coc_fail_active "$rc" startup_verify_failed camera_health true; else _coc_startup_fail "$rc" startup_verify_failed true; fi; return $?; }
    unset PIM_CAMERA_STARTUP_EXECUTOR
    projection=$(_coc_projection "$PIM_CAMERA_RUNTIME_JSON") || { rc=$?; if [ "$countered" = true ]; then _coc_fail_active "$rc" projection_failed camera_health true; else _coc_startup_fail "$rc" projection_failed true; fi; return $?; }
    _coc_persist_success "$projection" || { rc=$?; if [ "$countered" = true ]; then _coc_fail_active "$rc" state_write_failed state true; else _coc_startup_fail "$rc" state_write_failed true; fi; return $?; }
    if [ "$countered" = true ]; then cam_request_finish SUCCEEDED 0 || return $?; fi
    _cr_timing persisted
    cam_owner_set_lifecycle ACTIVE
    _cr_timing active
}

_coc_record_step() {
    local action=$1 status=$2 rc=$3 active id history next now
    active=$(cat "$(_cr_active_file)" 2>/dev/null) || return 69
    _cr_jq_memo id "$active" -r .id || return 70
    history=$(cat "$(_cr_history_file "$id")" 2>/dev/null) || return 70
    now=$(_cr_now)
    next=$(jq -c --arg action "$action" --arg id "$id" --arg status "$status" --argjson rc "$rc" --argjson now "$now" \
      '.actions += [{action:$action,request_id:$id,status:$status,rc:$rc,started_at:$now,finished_at:$now,countered:false}]' <<<"$history") || return 70
    _cr_atomic_write "$(_cr_history_file "$id")" "$next" || return 70
}

_coc_attach_source_result_locked() {
    local stage_result=$1 active updated id source_path source_mtime
    _cr_owner_lifecycle_in ACTIVE DEGRADED || return 69
    active=$(cat "$(_cr_active_file)" 2>/dev/null) || return 69
    _cr_record_owner_matches "$active" || return 69
    source_path=$(jq -r '.path | select(type == "string" and length > 0)' "$stage_result") || return 70
    source_mtime=$(jq -r '.mtime_ns | select(type == "number" and floor == . and . >= 0)' "$stage_result") || return 70
    updated=$(jq -c --arg source_path "$source_path" --argjson source_mtime "$source_mtime" \
      '.source_path=$source_path | .source_mtime=$source_mtime' <<<"$active") || return 70
    id=$(jq -r .id <<<"$active") || return 70
    _cr_mutation_guard "$active" active ACTIVE DEGRADED || return 69
    _cr_atomic_write "$(_cr_active_file)" "$updated" || return 70
    _cr_mutation_guard "$updated" transition_history ACTIVE DEGRADED || return 69
    _cr_history_request "$id" "$updated" || return 70
}

_coc_attach_source_result() { _cr_lock_call _coc_attach_source_result_locked "$1"; }

_coc_run_uncountered_step() {
    local action=$1 rc
    case "$action" in
        ord_restart) cam_restart_ord "$PIM_CAMERA_RUNTIME_JSON"; rc=$? ;;
        vcm_restart) cam_restart_vcm "$PIM_CAMERA_RUNTIME_JSON"; rc=$? ;;
        policy_reload) cam_reload_policy; rc=$? ;;
        gstapp_stop) cam_quiesce_gstapp "$PIM_CAMERA_RUNTIME_JSON"; rc=$? ;;
        *) return 64 ;;
    esac
    if [ "$rc" -eq 0 ]; then _coc_record_step "$action" SUCCEEDED 0 || return $?; else _coc_record_step "$action" FAILED "$rc" || return $?; fi
    return "$rc"
}

if ! declare -F _coc_policy_reload >/dev/null 2>&1; then
    _coc_policy_reload() {
        if declare -F GetConfig_ >/dev/null 2>&1; then GetConfig_; else return 0; fi
    }
fi
cam_reload_policy() { _coc_policy_reload; }

_coc_effective_steps() {
    local plan=$1 state owner_lifecycle target
    state=$(_coc_state_current) || return $?
    target=$(jq -r '.degraded_target // empty' <<<"$state")
    if [ "$(jq -r .dirty <<<"$state")" = true ]; then
        printf 'camera_hard_reset\n'
        if jq -e '.steps | index("policy_reload") != null' >/dev/null <<<"$plan" || [ "$target" = policy ]; then
            printf 'policy_reload\n'
        fi
        return 0
    fi
    if [ "$(jq -r .semantic_change <<<"$plan")" = true ]; then
        jq -r '.steps[]' <<<"$plan"
        return 0
    fi
    owner_lifecycle=$(jq -r .lifecycle "$(_cr_owner_file)") || return 69
    [ "$owner_lifecycle" = DEGRADED ] || return 0
    case "$target" in
        ord) printf 'ord_restart\n' ;;
        vcm) printf 'vcm_restart\n' ;;
        gstapp|gstApp|process) printf 'gstapp_restart\n' ;;
        policy) printf 'policy_reload\n' ;;
        camera|camera_health|health) printf 'module_reload\n' ;;
    esac
}

_coc_quiesce_steps() {
    local steps=$1
    if grep -Eq '^(camera_hard_reset|module_reload)$' <<<"$steps"; then cam_quiesce_consumers "$PIM_CAMERA_RUNTIME_JSON"; return $?; fi
    if grep -qx gstapp_restart <<<"$steps" && { grep -qx ord_restart <<<"$steps" || grep -qx vcm_restart <<<"$steps"; }; then
        cam_quiesce_consumers "$PIM_CAMERA_RUNTIME_JSON"; return $?
    fi
    if grep -qx gstapp_restart <<<"$steps"; then cam_quiesce_gstapp "$PIM_CAMERA_RUNTIME_JSON" || return $?; fi
    if grep -qx ord_restart <<<"$steps"; then cam_stop_ord "$PIM_CAMERA_RUNTIME_JSON" || return $?; fi
    if grep -qx vcm_restart <<<"$steps"; then cam_stop_process "$PIM_CAMERA_RUNTIME_JSON" vcm || return $?; fi
    return 0
}

_coc_step_target() {
    case "$1" in ord_restart) printf ord;; vcm_restart) printf vcm;; gstapp_restart) printf gstapp;; policy_reload) printf policy;; *) printf camera_health;; esac
}

_coc_fail_active() {
    local rc=$1 reason=$2 target=$3 dirty=$4 status
    status=$(jq -r .status "$(_cr_active_file)" 2>/dev/null || printf unknown)
    case "$status" in QUIESCING|RUNNING|VERIFYING) cam_request_transition FAILED >/dev/null 2>&1 || return $?;; esac
    cam_mark_degraded "$reason" "$target" "$dirty" >/dev/null 2>&1 || return $?
    cam_request_finish FAILED "$rc" >/dev/null 2>&1 || return $?
    return "$rc"
}

_coc_fail_retryable_liveness_gstapp() {
    local rc=$1 active id state history
    active=$(cat "$(_cr_active_file)" 2>/dev/null) || return 69
    _cr_request_schema "$active" || return 70
    jq -e '.type=="gstapp_restart" and .source=="liveness" and .reason=="gstapp process absent" and .status=="RUNNING"' >/dev/null <<<"$active" || return 70
    _cr_record_owner_ready "$active" RECOVERING || return 69
    id=$(jq -r .id <<<"$active") || return 70
    state=$(cat "$(_cr_state_file)" 2>/dev/null) || return 70
    history=$(cat "$(_cr_history_file "$id")" 2>/dev/null) || return 70
    _cr_counter_finish_pair_valid "$history" "$state" gstapp_restart "$id" || return 70
    jq -e --arg id "$id" --argjson rc "$rc" '
      .actions.gstapp_restart.last_request_id==$id and
      .actions.gstapp_restart.last_status=="FAILED" and
      .actions.gstapp_restart.last_rc==$rc and
      .actions.gstapp_restart.consecutive_failures>0
    ' >/dev/null <<<"$state" || return 70
    _cr_test_failpoint retryable_liveness_before_finish || return 70
    cam_request_finish FAILED "$rc" >/dev/null 2>&1 || return $?
    _cr_test_failpoint retryable_liveness_after_finish || return 70
    cam_owner_set_lifecycle ACTIVE >/dev/null 2>&1 || return $?
    return "$rc"
}

_coc_repair_retryable_liveness_gstapp_locked() {
    local owner state id history terminal result
    owner=$(_cr_owner_json) || return 69
    _cr_owner_matches_exported_context "$owner" || return 69
    _cr_owner_snapshot_live "$owner" || return 69
    _cr_owner_snapshot_lifecycle_in "$owner" RECOVERING || return 1
    [ ! -e "$(_cr_pending_file)" ] && [ ! -e "$(_cr_active_file)" ] || return 1
    state=$(cat "$(_cr_state_file)" 2>/dev/null) || return 70
    _cr_state_valid <<<"$state" || return 70
    id=$(jq -er '.actions.gstapp_restart.last_request_id | select(type=="string" and length>0)' <<<"$state") || return 70
    history=$(cat "$(_cr_history_file "$id")" 2>/dev/null) || return 70
    terminal=$(jq -ce '.request | select(type=="object")' <<<"$history") || return 70
    _cr_terminal_request_valid "$terminal" || return 70
    _cr_request_interruption_absent "$terminal" || return 70
    jq -e '.type=="gstapp_restart" and .source=="liveness" and .reason=="gstapp process absent" and .status=="FAILED" and (.rc|type=="number" and floor==. and .>0)' >/dev/null <<<"$terminal" || return 70
    _cr_record_owner_ready "$terminal" RECOVERING || return 69
    result=$(cat "$(_cr_result_file "$id")" 2>/dev/null) || return 70
    _cr_terminal_result_valid "$result" "$terminal" || return 70
    _cr_terminal_request_result_equal "$terminal" "$result" || return 70
    _cr_counter_finish_pair_valid "$history" "$state" gstapp_restart "$id" || return 70
    _cr_terminal_attribution_valid "$history" "$terminal" "$state" || return 70
    _cr_history_public_state_arithmetic_valid "$history" "$state" "$id" || return 70
    _cr_owner_set_lifecycle_locked ACTIVE
}

_coc_repair_retryable_liveness_gstapp() {
    local lifecycle
    _cr_load_owner_lifecycle || return 1
    lifecycle=$_CR_LIFECYCLE_VAL
    [ "$lifecycle" = RECOVERING ] || return 1
    _cr_lock_call _coc_repair_retryable_liveness_gstapp_locked
}

_coc_finish_preflight_failed() {
    local rc=$1 finish_rc
    cam_request_finish FAILED "$rc"
    finish_rc=$?
    [ "$finish_rc" -eq 0 ] || return "$finish_rc"
    return "$rc"
}

cam_apply_config_transaction() {
    local active type candidate plan steps step rc=0 projection dirty=false reason target
    active=$(cat "$(_cr_active_file)" 2>/dev/null) || return 69
    type=$(jq -r .type <<<"$active") || return 70
    [ "$type" = apply_config ] || return 64
    _cr_record_owner_ready "$active" ACTIVE DEGRADED || return 69
    reason=$(jq -r .reason <<<"$active")
    candidate=$(_coc_candidate_file)
    if ! cam_stage_source_candidate "$candidate" "$(_coc_stage_result_file)"; then
        _coc_finish_preflight_failed 64
        return $?
    fi
    _coc_attach_source_result "$(_coc_stage_result_file)" || { rc=$?; _coc_finish_preflight_failed "$rc"; return $?; }
    plan=$(_coc_plan_apply "$candidate") || { rc=$?; _coc_finish_preflight_failed "$rc"; return $?; }
    steps=$(_coc_effective_steps "$plan") || { rc=$?; _coc_finish_preflight_failed "$rc"; return $?; }
    cam_owner_set_lifecycle APPLYING_CONFIG || return $?
    cam_request_transition QUIESCING || return $?
    cam_executor_set_context || { rc=$?; _coc_fail_active "$rc" "$reason" executor false; return $?; }
    _coc_quiesce_steps "$steps" || { rc=$?; _coc_fail_active "$rc" "$reason" process false; return $?; }
    cam_request_transition RUNNING || return $?
    _coc_publish_candidate "$candidate" || { rc=$?; _coc_fail_active "$rc" "$reason" config false; return $?; }
    if grep -Eq '^(module_reload|camera_hard_reset)$' <<<"$steps"; then dirty=true; _coc_set_dirty true || { rc=$?; _coc_fail_active "$rc" "$reason" camera_health true; return $?; }; fi
    if grep -qx camera_hard_reset <<<"$steps"; then
        PIM_CAMERA_CONSUMERS_QUIESCED=1 cam_execute_action_step camera_hard_reset "$PIM_CAMERA_RUNTIME_JSON" || rc=$?
        [ "$rc" -eq 0 ] || { _coc_fail_active "$rc" "$reason" camera_health true; return $?; }
    else
        for step in gstapp_restart ord_restart vcm_restart; do
            grep -qx "$step" <<<"$steps" || continue
            if [ "$step" = gstapp_restart ]; then PIM_CAMERA_CONSUMERS_QUIESCED=1 cam_execute_action_step "$step" "$PIM_CAMERA_RUNTIME_JSON" || rc=$?; else _coc_run_uncountered_step "$step" || rc=$?; fi
            if [ "$rc" -ne 0 ]; then target=$(_coc_step_target "$step"); _coc_fail_active "$rc" "$reason" "$target" "$dirty"; return $?; fi
        done
        if grep -qx module_reload <<<"$steps"; then
            PIM_CAMERA_CONSUMERS_QUIESCED=1 cam_execute_action_step module_reload "$PIM_CAMERA_RUNTIME_JSON" || rc=$?
            [ "$rc" -eq 0 ] || { _coc_fail_active "$rc" "$reason" camera_health true; return $?; }
        fi
    fi
    if grep -qx policy_reload <<<"$steps"; then
        _coc_run_uncountered_step policy_reload || rc=$?
        if [ "$rc" -ne 0 ]; then _coc_fail_active "$rc" "$reason" policy "$dirty"; return $?; fi
    fi
    cam_request_transition VERIFYING || return $?
    _coc_verify_all || { rc=$?; _coc_fail_active "$rc" "$reason" camera_health "$dirty"; return $?; }
    projection=$(_coc_projection "$PIM_CAMERA_RUNTIME_JSON") || { rc=$?; _coc_fail_active "$rc" "$reason" camera_health "$dirty"; return $?; }
    _coc_persist_success "$projection" || { rc=$?; _coc_fail_active "$rc" "$reason" state true; return $?; }
    cam_request_finish SUCCEEDED 0 || return $?
    cam_owner_set_lifecycle ACTIVE
}

# 실패한 액션을 reboot_fallback 으로 올리지 않을지 판정한다 (이슈 #192).
# file_check_reboot 가 꺼져 있으면 데몬이 GetConfig_ 에서 PIM_CAMERA_AUTO_REBOOT=0 을 세운다. 그때 데몬이
# 스스로 낸 요청(source 가 monitor 또는 liveness)은 실패해도 재부팅으로 올리지 않는다. 요청은 FAILED 로
# 끝나고 owner 는 DEGRADED 가 된다. 그 뒤로는 데몬이 끊김 주기와 같은 간격마다 하드 리셋을 다시 낸다
# (chk_cam_operate.sh 의 maybe_retry_degraded). 운영자를 비롯한 다른 출처의 요청과, 변수가 없거나 0 이 아닌 경우는
# 지금까지처럼 올린다. 변수를 먼저 보므로 기본 설정에서는 jq 를 띄우지 않는다. source 를 읽지 못해도
# 지금까지처럼 올린다.  $1=active 요청 문서  $2=방금 실패한 액션
_coc_reboot_escalation_blocked() {
    local source
    [ "${PIM_CAMERA_AUTO_REBOOT:-1}" = 0 ] || return 1
    source=$(jq -r 'select(.source=="monitor" or .source=="liveness") | .source' <<<"$1" 2>/dev/null) || return 1
    [ -n "$source" ] || return 1
    PIM_CAMERA_ACTION_TAG=cam_operate_control _cra_log notice "reboot_fallback skipped after $2 failed: file_check_reboot is off (source=$source)"
    return 0
}

_coc_execute_recovery_active() {
    local active type reason rc=0 dirty=false target=camera_health projection entry_lifecycle followup_rc
    active=$(cat "$(_cr_active_file)" 2>/dev/null) || return 69
    # poll 이 같은 active 를 이미 검증·추출했다 — 메모로 jq 를 다시 띄우지 않는다 (이슈 #150).
    _cr_jq_memo type "$active" -r .type || return 70
    # claim 이 같은 텍스트의 .reason 을 미리 넣었다(이슈 #150). 없으면 예전과 같은 jq 다.
    _cr_jq_memo reason "$active" -r .reason || return 70
    if ! cam_validate_runtime "$PIM_CAMERA_RUNTIME_JSON"; then
        cam_request_finish FAILED 64 || return $?
        cam_mark_degraded CONFIG_INVALID config false || return $?
        return 64
    fi
    # 정지는 성공해도 owner 를 올려서는 안 된다 (아래 참조).  RECOVERING 으로 바꾸기
    # 전에 진입 시점 lifecycle 을 기억해 둔다.
    _cr_load_owner_lifecycle || return 70
    entry_lifecycle=$_CR_LIFECYCLE_VAL
    cam_owner_set_lifecycle RECOVERING || return $?
    cam_request_transition QUIESCING || return $?
    cam_request_transition RUNNING || return $?
    cam_executor_set_context || return $?
    case "$type" in
        module_reload|camera_hard_reset)
            dirty=true
            _coc_set_dirty true || { rc=$?; _coc_fail_active "$rc" "$reason" state true; return $?; }
            ;;
        gstapp_restart|gstapp_stop) target=gstapp ;;
    esac
    case "$type" in
        gstapp_restart) cam_execute_action_step gstapp_restart "$PIM_CAMERA_RUNTIME_JSON" || rc=$? ;;
        gstapp_stop) _coc_run_uncountered_step gstapp_stop || rc=$? ;;
        module_reload)
            cam_execute_action_step module_reload "$PIM_CAMERA_RUNTIME_JSON" || rc=$?
            if [ "$rc" -ne 0 ]; then rc=0; cam_execute_action_step camera_hard_reset "$PIM_CAMERA_RUNTIME_JSON" || rc=$?; fi
            if [ "$rc" -ne 0 ] && ! _coc_reboot_escalation_blocked "$active" camera_hard_reset; then rc=0; cam_execute_action_step reboot_fallback "$PIM_CAMERA_RUNTIME_JSON" || rc=$?; fi
            ;;
        camera_hard_reset)
            cam_execute_action_step camera_hard_reset "$PIM_CAMERA_RUNTIME_JSON" || rc=$?
            if [ "$rc" -ne 0 ] && ! _coc_reboot_escalation_blocked "$active" camera_hard_reset; then rc=0; cam_execute_action_step reboot_fallback "$PIM_CAMERA_RUNTIME_JSON" || rc=$?; fi
            ;;
        reboot_fallback) cam_execute_action_step reboot_fallback "$PIM_CAMERA_RUNTIME_JSON" || rc=$? ;;
        *) return 64 ;;
    esac
    if [ "$rc" -ne 0 ]; then
        if [ "$type" = gstapp_restart ] &&
           jq -e '.source=="liveness" and .reason=="gstapp process absent"' >/dev/null <<<"$active"; then
            _coc_fail_retryable_liveness_gstapp "$rc"
        else
            _coc_fail_active "$rc" "$reason" "$target" "$dirty"
        fi
        return $?
    fi
    cam_request_transition VERIFYING || return $?
    # 정지 액션의 성공 기준은 앱이 떠 있음이 아니라 없음이다.  _coc_verify_all 은
    # cam_wait_process_ready 로 consumer 가 준비되기를 기다리므로(:187) 정지 요청은
    # 원리적으로 그것을 통과할 수 없다 — 재시작은 cam_liveness_tick 이 나중에 스스로
    # 제출한다 (이슈 #113).
    if [ "$type" = gstapp_stop ]; then
        cam_verify_gstapp_absent "$PIM_CAMERA_RUNTIME_JSON" || { rc=$?; _coc_fail_active "$rc" "$reason" gstapp "$dirty"; return $?; }
        # 여기서 끝내고 _coc_projection/_coc_persist_success 로 가지 않는다.
        # _coc_persist_success 는 service-state 문서를 병합이 아니라 통째로 다시 쓰며
        # dirty:false, degraded_reason:null, degraded_target:null 과 새
        # last_successful_hardware_projection 을 박는다.  다른 action 은 _coc_verify_all
        # 이 카메라 정상을 증명한 뒤에만 그 지점에 닿지만, 정지의 성공 조건은 프로세스
        # 두 개의 부재뿐이다 — 하드웨어에 대해 아무것도 증명하지 않는다.  그대로 두면
        # 복구가 실패해 dirty 로 남은 보드에서 운영자의 killcam 한 번이 그 기록을 지우고
        # cam_plan_startup_action 의 다음 부팅 계획을 camera_hard_reset 에서
        # module_reload 로 강등시킨다.  cam_stop_process 는 프로세스가 이미 없으면 즉시
        # 0 을 돌려주므로 그 상태가 바로 복구 실패 직후의 정상 모습이다.
        cam_request_finish SUCCEEDED 0 || return $?
        # 같은 이유로 DEGRADED 를 ACTIVE 로 올리지 않는다.  진입 시점 lifecycle 로만
        # 되돌린다 (_cr_lifecycle_allowed 는 RECOVERING:ACTIVE 와 RECOVERING:DEGRADED
        # 를 허용한다).
        case "$entry_lifecycle" in
            ACTIVE|DEGRADED) cam_owner_set_lifecycle "$entry_lifecycle" || return $? ;;
            *) return 70 ;;
        esac
        # DEGRADED 에서는 아무도 재시작하지 않는다.  cam_monitor_control_iteration 은
        # ACTIVE 에서만 cam_liveness_tick 을 부르고, chk_cam_operate.sh 의
        # cam_submit_internal_action 도 ACTIVE 만 허용한다.  그러면 정지만 하고 앱이
        # 내려간 채 남는다 — killcam 을 쓰는 이유가 바로 앱을 다시 띄우는 것이므로
        # 그것은 정지가 아니라 고장이다.
        #
        # 진입 lifecycle 이 ACTIVE 였으면 같은 iteration 의 liveness 가 제출하므로 여기서
        # 아무것도 하지 않는다 (그 경로는 그대로 둔다).  DEGRADED 였으면 그 구멍만 명시적
        # 요청으로 메우고, 기다리지는 않는다.  degraded 를 정당하게 해제하는 것은 정지가
        # 아니라 성공한 재시작이고, 그 재시작은 평소의 완료 경로를 그대로 지나므로
        # service-state 정리도 거기서 일어난다.  lease 는 위 cam_request_finish 가 이미
        # 비웠으므로 지금 제출할 수 있다.
        #
        # 제출이 실패해도 정지 자체는 성공했고 그 결과는 이미 발행됐으므로 rc 를 바꾸지
        # 않는다.  대신 조용히 삼키지 않도록 err 로 남긴다.
        if [ "$entry_lifecycle" = DEGRADED ]; then
            followup_rc=0
            cam_request_submit gstapp_restart gstapp-stop-followup \
                "restart after stop on degraded owner" >/dev/null || followup_rc=$?
            [ "$followup_rc" -eq 0 ] || logger -p local0.err \
                "[CAM][cam_operate_control] gstapp_stop follow-up restart submit failed rc=$followup_rc" 2>/dev/null
        fi
        return 0
    fi
    # gstapp_restart 는 ord/vcm 을 건드리지 않으므로 둘을 요구하지 않는다.  성공하면 ACTIVE 로
    # 돌아가고 같은 순회의 cam_liveness_tick 이 없는 ord/vcm 을 되살린다 (이슈 #193).  다른
    # action 은 스스로 consumer 를 기동하므로 그대로 요구한다.
    local consumers=1
    [ "$type" != gstapp_restart ] || consumers=0
    _coc_verify_all "$consumers" || { rc=$?; _coc_fail_active "$rc" "$reason" camera_health "$dirty"; return $?; }
    projection=$(_coc_projection "$PIM_CAMERA_RUNTIME_JSON") || { rc=$?; _coc_fail_active "$rc" "$reason" camera_health "$dirty"; return $?; }
    _coc_persist_success "$projection" || { rc=$?; _coc_fail_active "$rc" "$reason" state true; return $?; }
    cam_request_finish SUCCEEDED 0 || return $?
    cam_owner_set_lifecycle ACTIVE
}

cam_execute_pending_request() {
    local file active type
    file=$(_cr_active_file)
    # NUL 바이트가 든 active 는 예전처럼 파일을 jq 로 읽는다: $(cat) 은 NUL 을 지우므로 그
    # 텍스트로는 jq 가 파일을 거부하던 판정(69)을 재현할 수 없다. read -d '' 는 NUL 을
    # 만났을 때만 0 이고 프로세스를 띄우지 않는다.
    if { IFS= read -r -d '' _ < "$file"; } 2>/dev/null; then
        type=$(jq -r .type "$file" 2>/dev/null) || return 69
    else
        active=$(cat "$file" 2>/dev/null) || return 69
        _cr_jq_memo type "$active" -r .type 2>/dev/null || return 69
    fi
    if [ "$type" = apply_config ]; then cam_apply_config_transaction; else _coc_execute_recovery_active; fi
}

cam_poll_pending_request() {
    local repair_rc=0 active type
    PIM_CAMERA_POLL_WORK_TYPE=
    # A persisted restore-pending marker forbids the recovery executor AND
    # same-iteration liveness. It is not a writer-fence authorization.
    _cr_qa_maintenance_barrier || return $?
    _coc_repair_retryable_liveness_gstapp || repair_rc=$?
    case "$repair_rc" in
        0) PIM_CAMERA_POLL_WORK_TYPE=repair; return 0 ;;
        1) ;;
        *) return "$repair_rc" ;;
    esac
    [ -f "$(_cr_pending_file)" ] || return 1
    cam_request_claim || return $?
    active=$(cat "$(_cr_active_file)" 2>/dev/null) || return 69
    _cr_request_schema "$active" || return 70
    _cr_record_owner_matches "$active" || return 69
    _cr_jq_memo type "$active" -r .type || return 70
    PIM_CAMERA_POLL_WORK_TYPE=$type
    cam_execute_pending_request
}

# DEGRADED 가 실패한 복구 요청에서 왔으면 0 (이슈 #192, chk_cam_operate.sh 의 maybe_retry_degraded 가 부른다).
# CAM_DEGRADED_CAUSE 에 "<degraded_target> <마지막 요청 종류>/<상태>" 를 남긴다(못 읽으면 unknown).
# 마지막 요청은 이력 디렉터리에서 가장 늦게 쓰인 파일이다. 정지 요청과 apply-config 도 이력에 남으므로,
# 실패한 복구 뒤에 그런 요청이 왔으면 대상이 아니다. degraded_target 은 액션이 실패하면 요청 종류를 따르고
# (gstapp_restart 는 gstapp, 재적재와 하드 리셋은 camera_health), 액션 뒤 검증이 실패하면 종류와 무관하게
# camera_health 다. 그래서 아래 네 조합만 받고, 그 밖의 대상과 요청 종류는 모두 대상에서 뺀다.
cam_degraded_by_failed_recovery() {
    local dir=$PIM_CAMERA_STATE_DIR/recovery/history last service history
    CAM_DEGRADED_CAUSE=unknown
    last=$(ls -t "$dir" 2>/dev/null | head -n 1)
    [ -n "$last" ] || return 1
    service=$(cat "$(_cr_service_file)" 2>/dev/null) || return 1
    history=$(cat "$dir/$last" 2>/dev/null) || return 1
    CAM_DEGRADED_CAUSE=$(jq -rn --argjson s "$service" --argjson h "$history" '"\($s.degraded_target // "none") \($h.request.type // "none")/\($h.request.status // "none")"' 2>/dev/null) || { CAM_DEGRADED_CAUSE=unknown; return 1; }
    case "$CAM_DEGRADED_CAUSE" in
        "camera_health gstapp_restart/FAILED"|"camera_health module_reload/FAILED"|"camera_health camera_hard_reset/FAILED"|"gstapp gstapp_restart/FAILED") return 0 ;;
    esac
    return 1
}

cam_monitor_control_iteration() {
    local reload_config=${1:-:} control_rc=0 lifecycle
    PIM_CAMERA_MONITOR_WORK_TYPE=
    PIM_CAMERA_MONITOR_DID_WORK=0
    PIM_CAMERA_MONITOR_STOPPING=0
    PIM_CAMERA_MONITOR_LIVENESS_RC=0
    PIM_CAMERA_MONITOR_LIFECYCLE=
    cam_poll_pending_request || control_rc=$?
    PIM_CAMERA_MONITOR_WORK_TYPE=${PIM_CAMERA_POLL_WORK_TYPE:-}
    case "$control_rc" in
        0)
            PIM_CAMERA_MONITOR_DID_WORK=1
            if [ "$PIM_CAMERA_MONITOR_WORK_TYPE" = apply_config ]; then
                "$reload_config" || return $?
            fi
            ;;
        1) ;;
        *) return "$control_rc" ;;
    esac
    _cr_load_owner_lifecycle || return 70
    lifecycle=$_CR_LIFECYCLE_VAL
    # 데몬 루프가 jq 없이 지금 lifecycle 을 보게 한다(chk_cam_operate.sh 의 maybe_retry_degraded).
    # shellcheck disable=SC2034  # 같은 셸에서 도는 데몬 루프가 읽는다
    PIM_CAMERA_MONITOR_LIFECYCLE=$lifecycle
    if [ "$lifecycle" = STOPPING ]; then
        PIM_CAMERA_MONITOR_STOPPING=1
    elif [ "$lifecycle" = ACTIVE ]; then
        cam_liveness_tick || PIM_CAMERA_MONITOR_LIVENESS_RC=$?
    fi
    return "$control_rc"
}

# 데몬 루프 끝의 대기 (이슈 #168 후속). 예전에는 sleep 2 였다 — 그 사이에 들어온 요청은 대기가
# 끝날 때까지(보드 실측 평균 1.35초, 작업 중에 오면 2.3초) claim 되지 않았다. 상한 $1 초를 전경
# sleep 하나로 기다리되, 그 sleep 의 pid 와 데몬 pid 를 $4 파일에 내놓는다. pending 을 쓴 submit 이
# 그 sleep 만 끝낸다(_cr_wake_monitor_wait) — 쉬는 동안의 비용은 예전 sleep 2 와 같다.
# $3 이 1 이면 poll 때부터 있었는데 이번 반복이 집지 않은 pending($2)이다 — 그것으로 깨면 루프가 쉬지
# 않고 돌므로 예전처럼 다 기다린다. 그 밖에 이미 있는 pending(poll 뒤에 생긴 것)이면 기다리지 않는다.
# pid 를 내놓은 뒤 pending 을 한 번 더 본다: 첫 확인과 게시 사이에 쓴 submit 은 아직 끝낼 pid 가
# 없었다. 이 재확인은 놓치는 구간을 좁힐 뿐이다 — 재확인 뒤·exec 전에 쓴 submit 은 comm 이 아직
# sleep 이 아니라 끝내지 못하고, 그 요청은 상한 안에 처리된다. 신호로 끊는 wait(sleep & + trap +
# wait)를 쓰지 않는 이유: 보드의 bash 5.0.17 은 trap 걸린 신호로 끊긴 wait 뒤 그 자식의 끝을 놓쳐,
# 같은 pid 를 다시 wait 하면 영원히 멈추고(오래 사는 자식 vcm 이 있을 때) 그렇지 않아도 작업 표에
# job 이 쌓인다(닫힌 PR #181). 내장 read -t 도 TERM trap 을 알람으로 끊는다(10/10 재현). 전경 sleep
# 동안 bash 는 trap 을 sleep 이 끝날 때까지 미룬다 — ExecStop[0] 의 TERM 은 주 pid 에만 간다. 그래서
# ExecStop[1] 은 잠금을 잡기 전에 게시된 sleep 을 끝내 데몬 trap 이 정지를 맡게 하고
# (cam_liveness_ordered_stop_systemd), 외부 정지가 데몬에 신호할 때도 그 sleep 을 끝낸다
# (_cl_signal_daemon_locked; 남은 pending 으로 다 기다리는 sleep 은 게시하지 않아 상한까지 간다). 끊긴 sleep 의
# "Terminated" 줄은 2>/dev/null 로 막는다. sleep 을 띄우지 못하면(0·99·신호가 아닌 값) 숨기지 않은
# sleep 으로 다시 기다린다 — 오류를 숨기지 않고, 그 sleep 이 뜨면 상한만큼 쉰다.
# 돌려주는 값: 0 이면 새 pending 으로 일찍 끝남, 1 이면 상한까지 기다림(또는 pending 없이 끊김).
cam_monitor_wait() {
    local limit=$1 pending=$2 stale=$3 wake=${4:-} rc=0
    if [ -f "$pending" ]; then
        [ "$stale" = 1 ] || return 0
        sleep "$limit"
        return 1
    fi
    { ( printf '%s %s\n' "$BASHPID" "$$" > "$wake"; [ ! -f "$pending" ] || exit 99; exec sleep "$limit" ); } 2>/dev/null || rc=$?
    { : > "$wake"; } 2>/dev/null
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 99 ] && [ "$rc" -lt 128 ]; then
        sleep "$limit"
        return 1
    fi
    [ "$rc" -ne 0 ] && [ -f "$pending" ] && return 0
    return 1
}
# 대기가 그것으로 깨면 안 되는 pending 인가: poll 때부터 있었는데($1 = 1) 이번 반복이 집지 않았다 —
# rc($2) 0 인데 일 종류($3)가 repair·빈 값이거나, rc 1(poll 이 pending 을 못 봄). 맞으면 0.
cam_monitor_pending_stale() {
    [ "$1" = 1 ] || return 1
    case "$2:$3" in 0:repair|0:|1:*) return 0 ;; esac
    return 1
}
# 루프 끝에서 부른다: pending 경로($1), poll 직전에 pending 이 있었는가($2 = 1), 이번 반복의 rc($3)와
# 일 종류($4)로 남은 pending 인지 정하고 2초까지 기다린다. $5 는 대기 pid 파일. 값은 cam_monitor_wait 와 같다.
cam_monitor_iteration_wait() {
    local stale=0
    ! cam_monitor_pending_stale "$2" "$3" "$4" || stale=1
    cam_monitor_wait 2 "$1" "$stale" "${5:-}"
}

cam_daemon_begin_stop() {
    cam_owner_set_lifecycle STOPPING
}

cam_daemon_finish_stop() {
    _cr_owner_lifecycle_in STOPPING || return 69
    _cr_remove "$(_cr_owner_file)" || return 70
}
