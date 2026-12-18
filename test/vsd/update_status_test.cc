// 실행 파일 없이 -std=gnu++14 -fsyntax-only 로 상태 전이를 검사한다.
#include "../../vsd/update_status.h"

constexpr bool completes(int wait_status, int progress, bool output_error, bool read_error) {
    UpdateState state;
    state.begin();
    if (progress != -1) state.progress(progress);
    if (output_error) state.fail();
    state.finish(wait_status, read_error);
    return state.available();
}

constexpr bool lifecycle() {
    UpdateState state;
    if (state.available() || !state.begin() || state.show_progress()) return false;
    state.progress(90);
    if (state.begin() || !state.show_progress()) return false;
    state.progress(100);
    if (state.show_progress()) return false;
    state.finish(0, false);
    if (!state.show_progress() || !state.begin() || state.show_progress()) return false;
    state.fail();
    state.progress(100);
    if (state.available() || state.show_progress() || state.begin()) return false;
    state.finish(0, false);
    if (state.available() || !state.begin()) return false;
    state.progress(90);
    state.finish(7 << 8, false);
    return !state.available() && !state.show_progress();
}

static_assert(lifecycle(), "중복 접수, 조기 완료, 오류 뒤 진행 및 재시작");
static_assert(completes(0, -1, false, false), "진행 출력이 없는 정상 종료");
static_assert(completes(0, 100, false, false), "정상 종료 후 완료");
static_assert(!completes(0, 90, false, false), "미완료 진행률");
static_assert(!completes(0, 101, false, false), "범위를 벗어난 진행률");
static_assert(!completes(0, -2, false, false), "음수 진행률");
static_assert(!completes(0, 100, true, false), "구버전 표준 출력 오류");
static_assert(!completes(0, 100, false, true), "파이프 읽기 오류");
static_assert(!completes(-1, 100, false, false), "자식 회수 실패");
static_assert(!completes(7 << 8, 100, false, false), "100 출력 뒤 종료값 7");
static_assert(!completes(7 << 8, -1, false, false), "출력 없이 종료값 7");
static_assert(!completes(9, 100, false, false), "신호 종료");

constexpr bool delayed_job() {
    UpdateState state;
    const auto limit = UpdateState::delay_seconds;
    if (state.phase(0) != UpdatePhase::Unknown || !state.begin()) return false;
    if (state.phase(limit - 1) != UpdatePhase::Running) return false;
    state.progress(100);
    if (state.phase(1) != UpdatePhase::Finishing) return false;
    if (state.phase(limit) != UpdatePhase::Delayed || state.begin()) return false;
    state.finish(0, false);
    if (state.phase(limit + 1) != UpdatePhase::Exited || !state.begin()) return false;
    state.fail();
    if (!state.running() || state.phase(1) != UpdatePhase::Failed) return false;
    state.finish(-1, true);
    return !state.running() && state.phase(limit) == UpdatePhase::Failed;
}

static_assert(delayed_job(), "지연과 재시작 후 결과 불명, 오류 회수, 지연 뒤 종료");
