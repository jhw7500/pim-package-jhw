#!/bin/bash
# Camera health v1 contract tests. No camera board is required.
# 사용법: bash test/camera_health/run_all.sh [1|2|3]
#   번호를 주면 그 묶음만 돌린다(CI 가 러너 세 대로 나눠 돌린다). 없으면 전부 돌린다.
set -eu

cd "$(dirname "$0")"

group=${1:-}
case "$group" in
    '' | 1 | 2 | 3) ;;
    *)
        echo "run_all.sh: 없는 묶음: $group (1, 2, 3 가운데 하나)" >&2
        exit 2
        ;;
esac

# CI 가 실제로 돈 시험을 확인하려고 주는 기록 파일. 시험이 이 러너를 다시 부르므로 물려주지 않는다.
ran_file=${CAMERA_TESTS_RAN_FILE:-}
unset CAMERA_TESTS_RAN_FILE

# 오래 걸리는 시험만 1·2 에 적는다. 나머지와 새 시험은 3 이라 빠지거나 겹치지 않는다.
# 묶음마다 약 300초다(2 는 CI 에서 cam_link 도 돌린다). 기울면 아래 "시험 시간" 줄을 보고 옮긴다.
group_of() {
    case "$1" in
        recovery_protocol_test.sh | cam_stop_order_test.sh) echo 1 ;;
        cam_operate_control_test.sh | cam_liveness_test.sh | request_parse_rc_test.sh) echo 2 ;;
        *) echo 3 ;;
    esac
}

run_test() {
    local rc=0 start=$SECONDS
    if [ -n "$group" ] && [ "$(group_of "$2")" != "$group" ]; then
        return 0
    fi
    command "$@" || rc=$?
    echo "시험 시간: $((SECONDS - start))초 $2 (종료 코드 $rc)"
    if [ -n "$ran_file" ]; then
        echo "camera_health/$2" >> "$ran_file"
    fi
    return "$rc"
}

# 아래 목록의 줄 모양은 계약 시험이 검사한다. 그래서 줄은 그대로 두고 두 명령을 감싼다.
python3() {
    run_test python3 "$@"
}
bash() {
    run_test bash "$@"
}

python3 schema_test.py
python3 max9296_package_config_test.py
python3 max9296_config_migration_test.py
python3 max9296_package_tools_test.py
python3 pim_guardian_startup_grace_test.py
python3 pim_guardian_sd_recovery_test.py
python3 runtime_consumer_path_test.py
python3 runtime_script_consumers_test.py
python3 state_schema_parity_test.py
python3 native_runtime_config_test.py
python3 ord_startup_failure_test.py
python3 config_expectation_test.py
python3 runtime_config_test.py
bash test_cam_state.sh
python3 recovery_cli_defaults_test.py
bash recovery_protocol_test.sh
bash recovery_guard_rc_test.sh
bash ord_single_owner_test.sh
bash cam_operate_control_test.sh
bash cam_liveness_test.sh
bash jq_memo_test.sh
bash monitor_wait_test.sh
bash final_stall_watch_test.sh
bash session_commit_open_segment_test.sh
bash sd_write_disable_flag_test.sh
bash request_semantics_test.sh
bash hard_reset_escalation_test.sh
bash request_parse_rc_test.sh
bash cam_stop_order_test.sh
python3 capture_probe_test.py
python3 max9296_producer_test.py
bash cam_fps_stack_cli_test.sh
python3 systemd_recovery_contract_test.py
python3 package_executable_test.py
python3 aggregator_test.py
python3 shadow_compare_test.py
bash config_bootstrap_test.sh
bash vpu_driver_swap_test.sh
