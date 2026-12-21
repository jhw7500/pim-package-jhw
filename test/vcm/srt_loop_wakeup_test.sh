#!/usr/bin/env bash
# vcm's SRT thread must sleep until the next cue is due instead of spinning, and
# must keep writing a cue every srt_period (500 ms).
#
# The runtime config gives srt_period in milliseconds (500), but the SRT loop
# handed it to usleep(), which takes microseconds, so the thread woke about
# 1,700 times a second on the board (#307).  The cues were still written every
# 500 ms because the write itself is gated by a millisecond comparison.  With
# the key absent, the default was 500*MSEC, which that gate read as 500 s, so
# no cue was written at all.
#
# This runs the aarch64 binary under the project's build container (binfmt
# qemu on the host) twice: with srt_period in the runtime JSON and without it.
# Each run starts from a start time two seconds in the past, so the SRT thread
# goes straight into its main loop.  Once the loop has done its first split
# (it then writes /tmp/start_video_time_chk), the run counts the voluntary
# context switches of every thread except the main one, whose own loop sleeps
# 10 ms by design, and then reads the cues the file writer produced.  Within a
# file the first cue starts at the split, so only the later cues are checked.
#
# Local only: CI does not build or run the C++ modules.  Run it after
# ./docker/build.sh vcm.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
IMAGE=pim-builder-ubuntu20.04-arm64
BIN=dist/pim/usr/local/bin/vcm
WINDOW=5        # seconds of sampling
LIMIT=50        # wakeups per second allowed for the busiest non-main thread
MIN_CUES=8      # cues expected by the end of the sampling window
SPAN_LO=480     # allowed span, in ms, of every cue after the first in a file
SPAN_HI=520

[ -x "$ROOT/$BIN" ] || { echo "missing $BIN - run ./docker/build.sh vcm first" >&2; exit 1; }
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "missing image $IMAGE" >&2; exit 1; }

run_case() {
    docker run --rm -e SRT_CASE="$1" -v "$ROOT:/w:ro" -w /w "$IMAGE" sh -c '
    set -eu
    mkdir -p /run/pim-camera/config
    python3 - <<PY
import json, os
ov = json.load(open("dist/pim/opt/pim/config/ord_vcm_conf.json"))
vhl = json.load(open("dist/pim/opt/pim/config/edgeconf_pim_base.json"))["VHL_CAM"]
vcm = dict(ov["VCM"])
vcm.update(srt_enable=True, srt_test=False, srt_auto_sync=True, srt_period=500, srt_delay=0,
           ops_enable=False, vib_test=False)
if os.environ["SRT_CASE"] == "default":
    del vcm["srt_period"]
json.dump({"VHL_CAM": vhl, "ORD": ov["ORD"], "VCM": vcm, "ETC": ov["ETC"]},
          open("/run/pim-camera/config/pim_runtime.json", "w"))
PY
    date -d "-2 sec" "+%Y%m%d %H:%M:%S" > /tmp/start_video_time
    '"$BIN"' > /tmp/vcm.out 2>&1 &
    pid=$!
    trap "kill $pid 2>/dev/null || true" EXIT
    for _ in $(seq 150); do
        [ -s /tmp/start_video_time_chk ] && break
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    if [ ! -s /tmp/start_video_time_chk ]; then
        echo "SRT_LOOP=not-reached"
        tail -n 20 /tmp/vcm.out
        exit 0
    fi
    echo "SRT_LOOP=reached"
    sleep 1
    snap() { for t in /proc/$pid/task/*; do echo "${t##*/} $(awk "/^voluntary_ctxt_switches/{print \$2}" "$t/status")"; done; }
    snap > /tmp/s0; sleep '"$WINDOW"'; snap > /tmp/s1
    awk -v pid="$pid" -v w='"$WINDOW"' "NR==FNR{a[\$1]=\$2; next} (\$1 in a){r=(\$2-a[\$1])/w; printf \"TID %s%s %.1f/s\n\", \$1, (\$1==pid?\" (main)\":\"\"), r; if (\$1!=pid && r>m) m=r} END{printf \"MAX_NONMAIN=%.1f\n\", m}" /tmp/s0 /tmp/s1
    python3 - <<PY
import glob
def ms(stamp):
    parts = stamp.strip().replace(",", ":").split(":")
    return int(parts[1]) * 60000 + int(parts[2]) * 1000 + int(parts[3])
total, later = 0, []
for path in sorted(glob.glob("/dev/shm/*-data.srt*")):
    spans = [ms(b) - ms(a) for a, b in (line.split(" --> ") for line in open(path) if " --> " in line)]
    total += len(spans)
    later += spans[1:]
print("CUES=%d" % total)
print("LATER_SPAN_MIN=%d" % (min(later) if later else -1))
print("LATER_SPAN_MAX=%d" % (max(later) if later else -1))
PY
' 2>&1 || true
}

check_case() {
    local name=$1 out max cues lo hi
    out=$(run_case "$name")
    echo "[$name]"
    echo "$out" | grep -v 'does not match the detected host platform' | sed 's/^/    /'
    echo "$out" | grep -q '^SRT_LOOP=reached$' || { echo "FAIL[$name]: the SRT thread never reached its main loop" >&2; return 1; }
    max=$(echo "$out" | sed -n 's/^MAX_NONMAIN=//p')
    [ -n "$max" ] || { echo "FAIL[$name]: no wakeup sample" >&2; return 1; }
    awk -v m="$max" -v l="$LIMIT" 'BEGIN{exit !(m < l)}' || {
        echo "FAIL[$name]: busiest non-main thread woke ${max}/s (limit ${LIMIT}/s) - the SRT loop is spinning" >&2
        return 1
    }
    cues=$(echo "$out" | sed -n 's/^CUES=//p')
    lo=$(echo "$out" | sed -n 's/^LATER_SPAN_MIN=//p')
    hi=$(echo "$out" | sed -n 's/^LATER_SPAN_MAX=//p')
    if [ -z "$cues" ] || [ "$cues" -lt "$MIN_CUES" ]; then
        echo "FAIL[$name]: ${cues:-no} cues written (want >= $MIN_CUES)" >&2
        return 1
    fi
    if [ -z "$lo" ] || [ -z "$hi" ] || [ "$lo" -lt "$SPAN_LO" ] || [ "$hi" -gt "$SPAN_HI" ]; then
        echo "FAIL[$name]: cue spans ${lo}..${hi} ms are outside ${SPAN_LO}..${SPAN_HI} ms" >&2
        return 1
    fi
    echo "PASS[$name]: busiest non-main thread ${max}/s, ${cues} cues, later spans ${lo}..${hi} ms"
}

rc=0
check_case key || rc=1
check_case default || rc=1
[ "$rc" -eq 0 ] || exit 1
echo "vcm SRT loop wakeups: PASS"
