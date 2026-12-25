#!/usr/bin/env python3
"""guardian 의 SD 복구가 어떻게 끝나도 멈춘 서비스를 되돌리는지 본다 (이슈 #345).

실제 pim_guardian.py 를 자식 프로세스로 띄우고 systemctl·blkid·fsck 만 가짜로 바꾼다. 가짜 systemctl 은
systemd 처럼 정지 작업을 따로 돌린다. 명령이 끊겨도 정지는 끝까지 가고, 시작은 그 정지를 기다린다.
"""

from __future__ import annotations

import argparse
import importlib.util
import os
import signal
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MODULE_PATH = ROOT / "dist/pim/opt/pim/bin/pim_guardian.py"
CARD_GLOB = "/sys/bus/mmc/devices/mmc1:*/block/mmcblk1/mmcblk1p1"

STUBS = {
    "logger": "#!/bin/bash\nexit 0\n",
    # hold <단계>: 그 단계에 들어왔다고 알리고, 끊을 시험이면 오래 머문다.
    "systemctl": r"""#!/bin/bash
S=$SD_TEST_DIR
hold() { : > "$S/at-$1"; [ "$SD_TEST_HOLD" != "$1" ] || sleep 20; }
settled() { while [ -e "$S/stopping" ]; do sleep 0.05; done; }
echo "$*" >> "$S/calls"
case "$1 $2" in
    "is-active cam-operate" | "is-active sd-mount")
        if [ "$2" = sd-mount ] && [ -e "$S/stopping" ]; then echo deactivating; exit 3; fi
        if [ "$2" = cam-operate ] && [ -e "$S/started" ]; then hold wait; fi
        if [ "$2" = cam-operate ] && [ ! -e "$S/asked" ]; then
            : > "$S/asked"
            case "$SD_TEST_CASE" in state-unreadable) exit 1 ;; state-query-hangs) exec sleep 20 ;; esac
        fi
        if [ -e "$S/$2" ]; then cat "$S/$2"; grep -qx active "$S/$2"; exit $(($? * 3)); fi
        echo inactive; exit 3 ;;
    "stop sd-mount")
        : > "$S/stopping"
        delay=0; [ "$SD_TEST_HOLD" != stop ] || delay=1
        setsid bash -c "sleep $delay; rm -f '$S/cam-operate' '$S/sd-mount' '$S/flag' '$S/stopping'" > /dev/null 2>&1 &
        : > "$S/at-stop"
        settled
        [ "$SD_TEST_CASE" != stop-fails ] ;;
    "start sd-mount")
        settled
        if [ -e "$S/fsck.pid" ] && grep -qs '^State:[[:space:]]*[^Z]' "/proc/$(cat "$S/fsck.pid")/status"; then
            : > "$S/fsck-at-mount"
        fi
        n=$(grep -cx 'start sd-mount' "$S/calls")
        [ "$n" -gt 1 ] || hold start
        case "$SD_TEST_CASE" in
            mount-service-fails) exit 1 ;;
            mount-service-hangs) exec sleep 20 ;;
            slow-restore) : > "$S/restoring"; sleep 1 || exit 1; : > "$S/restored" ;;
        esac
        echo active > "$S/sd-mount"
        if [ "$SD_TEST_CASE" = good ]; then echo 1 > "$S/flag"; echo active > "$S/cam-operate"; else echo 0 > "$S/flag"; fi
        : > "$S/started" ;;
    "start cam-operate")
        if [ "$SD_TEST_CASE" = slow-camera ]; then : > "$S/restoring"; sleep 1 || exit 1; : > "$S/restored"; fi
        echo active > "$S/cam-operate" ;;
    *) echo "unexpected: $*" >> "$S/unexpected"; exit 1 ;;
esac
""",
    "blkid": r"""#!/bin/bash
: > "$SD_TEST_DIR/at-detect"
[ "$SD_TEST_HOLD" != detect ] || exec sleep 20
[ "$SD_TEST_CASE" != no-filesystem ] || exit 2
echo ext4
""",
    "lsblk": "#!/bin/bash\nexit 0\n",
    "fsck.ext4": r"""#!/bin/bash
echo $$ > "$SD_TEST_DIR/fsck.pid"
[ "$SD_TEST_CASE" != fsck-ignores-term ] || trap '' INT TERM
[ "$SD_TEST_CASE" != output-closed-ignores-term ] || trap ': > "$SD_TEST_DIR/at-term"' TERM
echo checking
: > "$SD_TEST_DIR/at-fsck"
case "$SD_TEST_CASE" in
    fsck-fails | hangup-before-restoring | slow-camera | state-unreadable | state-query-hangs) exit 8 ;;
    fsck-times-out) exec sleep 20 ;;
    fsck-goes-silent) exec sleep 20 > /dev/null 2>&1 ;;
    output-closed | output-closed-ignores-term) while sleep 0.1; do echo checking; done ;;
esac
[ "$SD_TEST_HOLD" != fsck ] || exec sleep "${SD_TEST_FSCK_SEC:-20}"
""",
}


def load_guardian(work: Path):
    """제품 파일을 그대로 읽되, 이 PC 의 /tmp 와 SD 플래그 대신 시험 폴더를 쓰게 한다."""
    source = MODULE_PATH.read_text(encoding="utf-8")
    source = source.replace('"/tmp/', f'"{work}/tmp/').replace("/dev/shm/sd_mount_flag", f"{work}/flag")
    copy = work / "guardian_under_test.py"
    copy.write_text(source, encoding="utf-8")
    spec = importlib.util.spec_from_file_location("guardian_under_test", copy)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def hang_up_while_starting_fsck(work: Path) -> None:
    """검사 프로그램은 떴는데 Popen 이 아직 돌아오지 않은 순간에 HUP 을 보낸다."""
    real = subprocess.Popen

    def launch(command, *args, **kwargs):  # type: ignore[no-untyped-def]
        proc = real(command, *args, **kwargs)
        if command[0] == "fsck.ext4":
            while not (work / "at-fsck").exists():
                time.sleep(0.02)
            os.kill(os.getpid(), signal.SIGHUP)
        return proc

    subprocess.Popen = launch  # type: ignore[assignment,misc]


def hang_up_before_restoring(work: Path) -> None:
    """복구는 끝났고 되돌리기가 신호를 막기 직전에 첫 HUP 을 보낸다."""
    real = signal.pthread_sigmask

    def block(how, signals):  # type: ignore[no-untyped-def]
        if how == signal.SIG_BLOCK and signals and not (work / "hung-up").exists():
            (work / "hung-up").touch()
            os.kill(os.getpid(), signal.SIGHUP)
        return real(how, signals)

    signal.pthread_sigmask = block  # type: ignore[assignment]


HANDLED = (signal.SIGINT, signal.SIGHUP, signal.SIGTERM, signal.SIGQUIT)


def signal_setup() -> tuple[object, ...]:
    return (*[signal.getsignal(s) for s in HANDLED], signal.pthread_sigmask(signal.SIG_BLOCK, []))


def child_recover(work: Path) -> int:
    case = os.environ["SD_TEST_CASE"]
    guardian = load_guardian(work)
    guardian.FSCK_STOP_GRACE_SEC = 1.5
    if case == "hangup-while-starting-fsck":
        hang_up_while_starting_fsck(work)
    if case == "hangup-before-restoring":
        hang_up_before_restoring(work)
    guardian.SYSTEMCTL_TIMEOUT_SEC = 1.0 if case == "mount-service-hangs" else 60.0
    if case == "ignores-hup":
        signal.signal(signal.SIGHUP, signal.SIG_IGN)
    obj = object.__new__(guardian.PIMHealthGuardian)
    obj.args = argparse.Namespace(
        fsck_timeout=1 if case == "fsck-times-out" else 0,
        sd_ready_timeout_sec=0.3,
        sd_ready_poll_interval_sec=0.05,
    )
    before = signal_setup()
    result = obj._recover_sd_ro()
    print(f"RESULT {result} signals={'same' if before == signal_setup() else 'changed'}")
    return 0


def child_question(work: Path) -> int:
    """실제 반복문을 세 번 돌려 SD 검사를 묻는지 센다. 둘째 바퀴에서만 카드를 넣거나 뺀다."""
    guardian = load_guardian(work)
    guardian.SD_PRESENT_GLOB = str(work / "card*")
    args = argparse.Namespace(recovery=True, interval=1, fsck_timeout=0)
    obj = guardian.PIMHealthGuardian(args)
    mounted_ro = os.environ["SD_TEST_CASE"] == "read-only"
    obj.get_hw_metrics = lambda: (24.0, "OK", 40, 0, 0, True)
    obj.get_disk_usage = lambda _path: {
        "mounted": mounted_ro, "mode": "RO" if mounted_ro else "N/A", "usage": None,
        "size": "0G", "total_bytes": 0, "used_bytes": 0,
    }
    obj._handle_automatic_camera_recovery = lambda _bits: None
    turn = [1]
    answers: list[str] = []

    class NoAnswer:
        @staticmethod
        def readline() -> str:
            return "n\n"

    def ask(*_args: object) -> tuple[list[object], list[object], list[object]]:
        answers.append(str(turn[0]))
        return [NoAnswer], [], []

    def next_turn(_seconds: float) -> None:
        turn[0] += 1
        if turn[0] > 3:
            raise KeyboardInterrupt
        card = work / "card1"
        if card.exists():
            card.unlink()
        else:
            card.touch()

    guardian.select.select = ask
    guardian.sys.stdin = NoAnswer
    guardian.time.sleep = next_turn
    obj.start()
    print("ASKED " + ",".join(answers))
    return 0


class Case:
    """한 번의 복구. 끝난 뒤 두 서비스와 검사 프로그램이 어떤 상태인지 담는다."""

    def __init__(self, base: Path, name: str, *, case: str = "", camera: str = "active",
                 hold: str = "", signals: tuple[int, ...] = (), only_guardian: bool = False,
                 close_output: bool = False, fsck_sec: str = "20", signal_at: str = "",
                 gap: float | None = None, storm: bool = False) -> None:
        self.name = name
        work = base / name.replace(" ", "-")
        (work / "tmp").mkdir(parents=True)
        bin_dir = work / "bin"
        bin_dir.mkdir()
        for tool, text in STUBS.items():
            (bin_dir / tool).write_text(text, encoding="utf-8")
            (bin_dir / tool).chmod(0o755)
        (work / "sd-mount").write_text("active\n", encoding="utf-8")
        (work / "flag").write_text("0\n", encoding="utf-8")
        if camera:
            (work / "cam-operate").write_text(camera + "\n", encoding="utf-8")
        env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}", SD_TEST_DIR=str(work),
                   SD_TEST_CASE=case, SD_TEST_HOLD=hold, SD_TEST_FSCK_SEC=fsck_sec, PYTHONUNBUFFERED="1")
        # 끊긴 명령의 가짜 프로그램이 출력을 쥐고 있어도 기다리지 않게 파일로 받는다.
        log = work / "output"
        with log.open("w", encoding="utf-8") as sink:
            proc = subprocess.Popen([sys.executable, str(Path(__file__).resolve()), "--child-recover", str(work)],
                                    env=env, stdout=subprocess.PIPE if close_output else sink,
                                    stderr=subprocess.STDOUT, start_new_session=True)
        self.reached = True
        if hold or close_output:
            marker = work / f"at-{hold or 'fsck'}"
            deadline = time.monotonic() + 30
            while not marker.exists() and proc.poll() is None and time.monotonic() < deadline:
                time.sleep(0.02)
            self.reached = marker.exists() and proc.poll() is None
            time.sleep(0.2)
        if proc.stdout is not None:
            proc.stdout.close()
        if signal_at:
            deadline = time.monotonic() + 30
            while not (work / signal_at).exists() and proc.poll() is None and time.monotonic() < deadline:
                time.sleep(0.02)
            self.reached = self.reached and (work / signal_at).exists() and proc.poll() is None
        for index, number in enumerate(signals):
            if index and gap is not None:
                time.sleep(gap)
            elif index:
                # 둘째 신호는 서비스를 되돌리는 도중에 보낸다.
                deadline = time.monotonic() + 30
                while not (work / "restoring").exists() and time.monotonic() < deadline:
                    time.sleep(0.02)
                time.sleep(0.2)
                self.reached = self.reached and (work / "restoring").exists() and not (work / "restored").exists()
            try:
                os.kill(proc.pid, number) if only_guardian else os.killpg(proc.pid, number)
            except ProcessLookupError:
                pass
        cut_at = time.monotonic()
        while storm and time.monotonic() - cut_at < 1 and proc.poll() is None:
            os.killpg(proc.pid, signals[0])
        hung = False
        try:
            proc.wait(timeout=40)
        except subprocess.TimeoutExpired:
            hung = True
            proc.kill()
            proc.wait()
        # 가짜 프로그램은 20초를 머문다. 신호를 받고도 그것을 다 기다리면 느린 것이다.
        self.slow = bool(signals) and time.monotonic() - cut_at > 12
        self.output = "HUNG" if hung else log.read_text(encoding="utf-8")
        # 끊긴 정지 작업이 뒤에서 끝난 다음의 상태를 본다.
        deadline = time.monotonic() + 5
        while (work / "stopping").exists() and time.monotonic() < deadline:
            time.sleep(0.05)
        self.camera = (work / "cam-operate").exists()
        self.mount = (work / "sd-mount").exists()
        self.calls = (work / "calls").read_text(encoding="utf-8").splitlines()
        self.unexpected = (work / "unexpected").exists()
        self.fsck_at_mount = (work / "fsck-at-mount").exists()
        self.cut_while_restoring = (work / "restoring").exists() and not (work / "restored").exists()
        self.returncode = proc.returncode
        self.fsck_left = False
        pid_file = work / "fsck.pid"
        if pid_file.exists():
            pid = int(pid_file.read_text(encoding="utf-8"))
            try:
                state = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8").rsplit(")", 1)[1].split()[0]
                self.fsck_left = state != "Z"
            except OSError:
                pass
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass

    def state(self) -> str:
        return (f"camera={self.camera} sd-mount={self.mount} fsck_left={self.fsck_left} "
                f"fsck_at_mount={self.fsck_at_mount} cut={self.cut_while_restoring} slow={self.slow} reached={self.reached} "
                f"rc={self.returncode} calls={self.calls} output={self.output[-300:]!r}")


class Tests:
    def __init__(self) -> None:
        self.passed = 0
        self.failed = 0

    def check(self, condition: bool, label: str, detail: str = "") -> None:
        if condition:
            self.passed += 1
            print(f"  OK   {label}")
        else:
            self.failed += 1
            print(f"  FAIL {label}: {detail}")

    def run(self) -> int:
        print("=== pim guardian SD recovery ===")
        with tempfile.TemporaryDirectory(prefix="guardian-sd-recovery.") as raw:
            base = Path(raw)
            self.recovery_tests(base)
            self.question_tests(base)
        print()
        print(f"guardian SD recovery: {self.passed} passed / {self.failed} failed")
        return 1 if self.failed else 0

    def recovery_tests(self, base: Path) -> None:
        phases = ("stop", "detect", "fsck", "start", "wait")
        plans: list[tuple[str, dict[str, object]]] = [
            ("good", {"case": "good"}),
            ("no filesystem or no card", {"case": "no-filesystem"}),
            ("fsck fails", {"case": "fsck-fails"}),
            ("fsck times out", {"case": "fsck-times-out"}),
            ("fsck passes but the card stays read-only", {"case": "still-read-only"}),
            ("sd-mount stop fails", {"case": "stop-fails"}),
            ("sd-mount start fails", {"case": "mount-service-fails"}),
            ("sd-mount start hangs", {"case": "mount-service-hangs"}),
            ("camera was still starting", {"case": "fsck-fails", "camera": "activating"}),
            ("camera was stopped, recovery fails", {"case": "fsck-fails", "camera": ""}),
            ("camera had failed, recovery fails", {"case": "fsck-fails", "camera": "failed"}),
            ("camera was stopping, recovery fails", {"case": "fsck-fails", "camera": "deactivating"}),
            ("camera was stopped, recovery works", {"case": "good", "camera": ""}),
            ("output closed during fsck", {"case": "output-closed", "close_output": True}),
            ("fsck ignores TERM", {"case": "fsck-ignores-term", "hold": "fsck", "signals": (signal.SIGTERM,),
                                   "only_guardian": True}),
            ("Ctrl-C again while bringing back", {"case": "slow-restore", "hold": "fsck",
                                                  "signals": (signal.SIGINT, signal.SIGINT)}),
            ("hangup while bringing back", {"case": "slow-restore", "hold": "fsck",
                                            "signals": (signal.SIGINT, signal.SIGHUP)}),
            ("hangup is ignored by the caller", {"case": "ignores-hup", "hold": "fsck", "signals": (signal.SIGHUP,),
                                                 "only_guardian": True, "fsck_sec": "1"}),
        ]
        # 신호가 연달아 온다. 터미널이 닫힐 때 HUP 이 두 번 오기도 하고, 기다리다 Ctrl-C 를 더 누르기도 한다.
        for label, number in (("Ctrl-C", signal.SIGINT), ("TERM", signal.SIGTERM), ("hangup", signal.SIGHUP)):
            plans.append((f"fsck ignores INT and TERM, {label} comes twice",
                          {"case": "fsck-ignores-term", "hold": "fsck", "signals": (number, number), "gap": 0.2,
                           "only_guardian": number == signal.SIGHUP}))
        plans += [
            ("hangup while fsck is being started", {"case": "hangup-while-starting-fsck", "hold": "fsck"}),
            ("hangup just before bringing back", {"case": "hangup-before-restoring"}),
            ("hangup while fsck is being ended after an output error",
             {"case": "output-closed-ignores-term", "close_output": True, "signal_at": "at-term",
              "signals": (signal.SIGHUP,), "only_guardian": True}),
            ("first hangup while bringing back", {"case": "slow-camera", "signal_at": "restoring",
                                                  "signals": (signal.SIGHUP,)}),
            ("TERM while fsck runs on without output", {"case": "fsck-goes-silent", "hold": "fsck",
                                                        "signals": (signal.SIGTERM,), "only_guardian": True}),
            ("camera state unreadable", {"case": "state-unreadable"}),
            ("camera state query hangs", {"case": "state-query-hangs"}),
        ]
        for phase in phases:
            plans.append((f"TERM and hangup at once in {phase}",
                          {"hold": phase, "signals": (signal.SIGTERM, signal.SIGHUP), "gap": 0.0, "only_guardian": True}))
            plans.append((f"two hangups in {phase}",
                          {"hold": phase, "signals": (signal.SIGHUP, signal.SIGHUP), "gap": 0.02}))
            plans.append((f"hangups without a pause in {phase}",
                          {"hold": phase, "signals": (signal.SIGHUP,), "storm": True}))
            plans.append((f"Ctrl-\\ in {phase}", {"hold": phase, "signals": (signal.SIGQUIT,)}))
            plans.append((f"Ctrl-C in {phase}", {"hold": phase, "signals": (signal.SIGINT,)}))
            plans.append((f"hangup in {phase}", {"hold": phase, "signals": (signal.SIGHUP,)}))
            plans.append((f"TERM to the guardian in {phase}",
                          {"hold": phase, "signals": (signal.SIGTERM,), "only_guardian": True}))
        with ThreadPoolExecutor(max_workers=8) as pool:
            cases = list(pool.map(lambda plan: Case(base, plan[0], **plan[1]), plans))  # type: ignore[arg-type]

        for case in cases:
            want_camera = case.name not in ("camera was stopped, recovery fails", "camera had failed, recovery fails",
                                            "camera was stopping, recovery fails")
            want_mount = case.name not in ("sd-mount start fails", "sd-mount start hangs")
            self.check(
                case.reached and case.camera == want_camera and case.mount == want_mount
                and not case.fsck_left and not case.fsck_at_mount and not case.cut_while_restoring
                and not case.slow and not case.unexpected and case.output != "HUNG",
                f"{case.name}: camera {'back' if want_camera else 'left stopped'}, no fsck left", case.state(),
            )

        named = {case.name: case for case in cases}
        good = named["good"]
        self.check(
            "RESULT True" in good.output
            and [call for call in good.calls if not call.startswith("is-active")] == ["stop sd-mount", "start sd-mount"],
            "a recovery that works starts nothing on its own", good.state(),
        )
        self.check(
            [line for line in good.output.splitlines() if line.startswith("[RECOVERY]")] == [
                "[RECOVERY] [1/5] Stopping sd-mount service... OK",
                "[RECOVERY] [2/5] Detected filesystem: ext4",
                "[RECOVERY] [3/5] Running fsck.ext4 -y /dev/mmcblk1p1 (timeout no limit)",
                "[RECOVERY] [3/5] Filesystem check... OK (0s)",
                "[RECOVERY] [3/5] RO recovery flag set for automnt",
                "[RECOVERY] [4/5] Starting sd-mount service... OK",
                "[RECOVERY] [5/5] Waiting for SD availability and cam-operate...",
                "[RECOVERY] [5/5] SD and cam-operate ready... OK",
            ],
            "a recovery that works prints what it printed before", good.output,
        )
        for case in cases:
            if "RESULT" in case.output:
                self.check("signals=same" in case.output, f"{case.name}: signal handlers and mask restored", case.output[-200:])
        for phase, later in (("stop", "[2/5]"), ("detect", "[3/5]"), ("fsck", "[4/5]"), ("start", "[5/5]")):
            cut = [named[f"{what} in {phase}"] for what in ("Ctrl-C", "hangup", "TERM to the guardian")]
            self.check(not any(later in case.output or "[4/5]" in case.output and phase != "start" for case in cut),
                       f"cut in {phase}: goes no further", " | ".join(case.state() for case in cut))
        for phase in phases:
            self.check(named[f"hangup in {phase}"].returncode == 128 + signal.SIGHUP,
                       f"hangup in {phase} ends the guardian", named[f"hangup in {phase}"].state())
            self.check(named[f"Ctrl-\\ in {phase}"].returncode == 128 + signal.SIGQUIT,
                       f"Ctrl-\\ in {phase} ends the guardian", named[f"Ctrl-\\ in {phase}"].state())
            self.check(named[f"TERM to the guardian in {phase}"].returncode == 128 + signal.SIGTERM,
                       f"TERM in {phase} ends the guardian", named[f"TERM to the guardian in {phase}"].state())
        for when in ("just before", "while"):
            first = named["hangup just before bringing back" if when == "just before" else "first hangup while bringing back"]
            self.check(first.returncode == 128 + signal.SIGHUP,
                       f"a first hangup {when} bringing back ends the guardian afterwards", first.state())
        ignored = named["hangup is ignored by the caller"]
        self.check("RESULT" in ignored.output and "Filesystem check... OK" in ignored.output,
                   "a hangup the caller ignores does not stop the recovery", ignored.state())

    def question_tests(self, base: Path) -> None:
        for case, card_first, want, label in (
            ("not-mounted", False, "ASKED 2", "no card: not asked; asked once the card is there"),
            ("not-mounted", True, "ASKED 1,3", "card there but not mounted: asked, and asked again after re-insert"),
            ("read-only", True, "ASKED 1,3", "card mounted read-only: asked, and asked again after re-insert"),
        ):
            work = base / f"question-{case}-{card_first}"
            (work / "tmp").mkdir(parents=True)
            bin_dir = work / "bin"
            bin_dir.mkdir()
            (bin_dir / "logger").write_text(STUBS["logger"], encoding="utf-8")
            (bin_dir / "logger").chmod(0o755)
            (work / "flag").write_text("0\n", encoding="utf-8")
            if card_first:
                (work / "card1").touch()
            env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}", SD_TEST_CASE=case,
                       PIM_CAMERA_RUNTIME_JSON=str(work / "none.json"))
            done = subprocess.run([sys.executable, str(Path(__file__).resolve()), "--child-question", str(work)],
                                  env=env, capture_output=True, text=True, timeout=60)
            self.check(want in done.stdout.splitlines(), label, (done.stdout + done.stderr)[-400:])
        self.check(f'SD_PRESENT_GLOB = "{CARD_GLOB}"' in MODULE_PATH.read_text(encoding="utf-8")
                   and f'SD_PRESENT_GLOB="{CARD_GLOB}"' in
                   (MODULE_PATH.parent / "automnt_sd_for_emmc_boot.sh").read_text(encoding="utf-8"),
                   "the guardian and the mount script look for the card at the same place")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--child-recover"]:
        raise SystemExit(child_recover(Path(sys.argv[2])))
    if sys.argv[1:2] == ["--child-question"]:
        raise SystemExit(child_question(Path(sys.argv[2])))
    raise SystemExit(Tests().run())
