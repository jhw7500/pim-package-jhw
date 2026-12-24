#!/bin/bash
# 카메라 링크 판정·복구 로직 테스트 전체 실행
# 사용법: bash test/cam_link/run_all.sh [-v]
#   -v : 각 테스트의 상세 출력까지 표시
#
# 하드웨어 없이 동작한다. 실패가 하나라도 있으면 종료코드 1.
cd "$(dirname "$0")" || exit 1

# CI 가 실제로 돈 시험을 확인하려고 주는 기록 파일
ran_file=${CAMERA_TESTS_RAN_FILE:-}
unset CAMERA_TESTS_RAN_FILE

VERBOSE=0
[ "$1" = "-v" ] && VERBOSE=1

TESTS=(
    ctrl3_classify_test.sh
    streak_test.sh
    channel_error_clear_test.sh
    escalation_test.sh
    file_check_startup_hold_test.sh
    partial_prepare_floor_test.sh
    monitor_ladder_test.sh
    isp_evidence_log_test.sh
    unlocked_floor_test.sh
    ladder_hold_retry_test.sh
    submit_internal_action_log_test.sh
    startup_timing_policy_test.sh
    config_default_test.sh
    recovery_actions_test.sh
    jq_budget_test.sh
    recovery_actions_safety_test.sh
    bg_process_scan_test.sh
    recovery_launch_safety_test.sh
    legacy_wrapper_test.sh
    submission_notice_test.sh
    initcam_modprobe_test.sh
    flag_e2e_test.sh
    check_loop_fork_test.sh
    monitor_read_fork_test.sh
    disk_io_monitor_test.sh
    disconnect_log_test.sh
    mcp4018_addr_test.sh
    frame_sync_test.sh
)

fail=0
for t in "${TESTS[@]}"; do
    start=$SECONDS
    if [ "$VERBOSE" -eq 1 ]; then
        echo "═══ $t ═══"
        bash "$t" && r=0 || r=1
        echo
    else
        out=$(bash "$t" 2>&1) && r=0 || r=1
        [ "$r" -ne 0 ] && { echo "$out"; echo; }
    fi
    if [ "$r" -eq 0 ]; then
        printf "PASS  %s (%d초)\n" "$t" "$((SECONDS - start))"
    else
        printf "FAIL  %s (%d초)\n" "$t" "$((SECONDS - start))"
        fail=1
    fi
    [ -z "$ran_file" ] || echo "cam_link/$t" >> "$ran_file"
done

echo
if [ "$fail" -eq 0 ]; then
    echo "전체 통과 (${#TESTS[@]}개)"
else
    echo "실패 있음"
fi
exit $fail
