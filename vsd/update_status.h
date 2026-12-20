#pragma once

#include <sys/wait.h>

// TCP 접수와 자식 종료를 분리한다. 오류가 나도 자식을 회수할 때까지 재진입을 막는다.
enum class UpdatePhase { Unknown, Running, Finishing, Delayed, Failed, Exited };

class UpdateState {
public:
    constexpr bool begin() {
        if (running_) return false;
        started_ = true;
        running_ = true;
        failed_ = false;
        percent_ = -1;
        return true;
    }

    constexpr void fail() { failed_ = true; }

    constexpr void progress(int percent) {
        if (percent < 0 || percent > 100) fail();
        else percent_ = percent;
    }

    constexpr void finish(int status, bool read_error) {
        if (read_error || status == -1 || !WIFEXITED(status) || WEXITSTATUS(status) != 0)
            fail();
        // 직접 DEB는 진행률을 출력하지 않을 수 있다.
        if (percent_ >= 0 && percent_ < 100) fail();
        running_ = false;
    }

    // 검토용 진단 기준이다. 기한을 넘겨도 자식을 종료하거나 잠금을 풀지 않는다.
    static constexpr long delay_seconds = 30 * 60;
    constexpr UpdatePhase phase(long elapsed) const {
        if (!started_) return UpdatePhase::Unknown;
        if (running_ && elapsed >= delay_seconds) return UpdatePhase::Delayed;
        if (failed_) return UpdatePhase::Failed;
        if (!running_) return UpdatePhase::Exited;
        return percent_ == 100 ? UpdatePhase::Finishing : UpdatePhase::Running;
    }
    constexpr bool running() const { return running_; }
    constexpr bool available() const { return !failed_; }
    constexpr bool show_progress() const {
        return available() && percent_ >= 0 && (!running_ || percent_ != 100);
    }

private:
    bool started_ = false;
    bool running_ = false;
    bool failed_ = true;
    int percent_ = -1;
};
