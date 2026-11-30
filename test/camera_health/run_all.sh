#!/bin/bash
# Camera health v1 contract tests. No camera board is required.
set -eu

cd "$(dirname "$0")"
python3 schema_test.py
python3 max9296_package_config_test.py
python3 max9296_config_migration_test.py
python3 max9296_package_tools_test.py
python3 pim_guardian_startup_grace_test.py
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
bash sd_write_disable_flag_test.sh
bash request_semantics_test.sh
bash request_parse_rc_test.sh
bash cam_stop_order_test.sh
python3 capture_probe_test.py
python3 max9296_producer_test.py
bash cam_fps_stack_cli_test.sh
python3 systemd_recovery_contract_test.py
python3 qa_maintenance_start_interlock_test.py
python3 qa_config_guard_marker_test.py
python3 qa_restore_worker_test.py
python3 qa_writer_fd_audit_test.py
python3 qa_owner_fence_review_test.py
bash qa_maintenance_status_test.sh
bash qa_owner_observe_test.sh
python3 package_executable_test.py
python3 aggregator_test.py
python3 shadow_compare_test.py
bash config_bootstrap_test.sh
bash vpu_driver_swap_test.sh
