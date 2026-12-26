#!/usr/bin/env bash
# An event copy must hold the videos of every enabled camera, not only the subtitles.
#
# ORD copies the event minute by file name (target_copy, the default).  When one
# of those files is missing, or when target_copy is off, it copies the newest
# files instead and counts them from the number of cameras.  That number was
# never set, so it copied the newest file only and still answered "success".
#
# Scope: the real ord program, built from ord/ and run in a container on a small
# tmpfs at /mnt/sd_cam, asked for a copy over TCP like the vehicle does.  Every
# case gets its own container and they run at the same time (about 70 seconds in
# all).  It does not touch a board or a real card.
#
# usage: event_copy_test.sh [case ...]      default: every case
#   ORD_TEST_IMAGE  build image with libjson-c and libhiredis (docker/build-image.sh makes the default one)
#   ORD_SRC_DIR     ord sources to test, e.g. an older revision as a control
set -euo pipefail

CASES="newest_files camera_missing_end camera_missing_start plain_by_name"

# ---------------------------------------------------------------- in the container
SD=/mnt/sd_cam
fail() { echo "FAIL $CASE: $*"; grep -E "CPY|EVT" /tmp/ord.log | tail -n 12; exit 1; }
minute() {  # start time, channels: the files of one minute
    local c n; n=VD3001_$(date -d "@$1" "+%Y%m%d_%H%M$SEC")
    for c in $2; do echo "$c" > "$SD/$n-ch$c.mp4"; touch -d "@$(($1 + 60 + c))" "$SD/$n-ch$c.mp4"; done
    echo srt > "$SD/$n-data.srt"; touch -d "@$(($1 + 64))" "$SD/$n-data.srt"
}
copied() { find "$SD/event" -type f -name "evt_VD3001_$(date -d "@$1" +%Y%m%d_%H%M)*" | wc -l; }
want() { [ "$2" = "$3" ] || fail "$1: got $2, want $3 | event: $(find "$SD/event" -type f -printf '%f ')"; }

run_case() {
    CASE=$1 SEC=00
    local target=true cams="0 1 2 3" margin=10 age=35 start
    # The age of the running video decides what is copied: in its first margin seconds the minute before
    # as well, in its last ones the minute after as well.  ORD copies when the last of them is over.
    case $CASE in
    newest_files) target=false SEC=%S ;;             # here ORD reads the time from the newest name
    camera_missing_start) margin=29 age=15 cams="0 1 3" ;;
    camera_missing_end) margin=20 age=48 cams="0 1 3" ;;
    esac
    start=$(($(date +%s) - age))
    mkdir -p /run/pim-camera/config "$SD/event"
    cat > /run/pim-camera/config/pim_runtime.json <<EOF
{"VHL_CAM": {"vhl_name": "VD3001", "recording_time": 1, "event_storage_size": 50, "event_auto_remove": true, "muxer": "mp4", "tmp_path": "/dev/shm",
  "i2c1": {"ch2": {"enable": true}, "ch3": {"enable": true}}, "i2c2": {"ch0": {"enable": true}, "ch1": {"enable": true}}},
 "ORD": {"disk_manage": false, "target_copy": $target, "copy_margin_sec": $margin, "evt_copy_delay": 0, "disk_limit_per": 95, "disk_limit_file": 1000,
  "disk_manage_period": 40, "vhl_max": 2, "debug_level": 7, "log_level": 0, "port_num": 10007},
 "VCM": {"srt_enable": true}}
EOF
    minute $((start - 60)) "0 1 2 3"; minute "$start" "$cams"
    [ "$CASE" != camera_missing_end ] || minute $((start + 60)) "$cams"
    date -d "@$start" '+%Y%m%d %H:%M:%S' > /tmp/start_video_time_cpy
    /build/ord > /tmp/ord.log 2>&1 &
    ORD=$!
    # 12853: vehicle, 41004: event request, 1: copy; the last byte of the answer, 41005, is the result
    python3 - <<'EOF' > /tmp/answer || fail "no answer"
import socket, struct, time
for _ in range(100):
    try:
        s = socket.create_connection(("127.0.0.1", 10007), 5); break
    except OSError:
        time.sleep(0.1)
s.settimeout(90)
s.sendall(struct.pack("!H6sHB", 12853, b"VD3001", 41004, 1))
data = b""
while len(data) < 12 or struct.unpack("!H", data[8:10])[0] != 41005:     # other packets report camera errors
    data = data[12:] if len(data) >= 12 else data + s.recv(12 - len(data))
print(data[11])
EOF
    want "answer" "$(cat /tmp/answer)" 1
    case $CASE in
    newest_files | plain_by_name) want "every file of the minute" "$(copied "$start") $(find "$SD/event" -type f | wc -l)" "5 5" ;;
    camera_missing_start) want "the minute and the one before" "$(copied "$start") $(copied $((start - 60)))" "4 5" ;;
    camera_missing_end) want "the minute and the next one" "$(copied "$start") $(copied $((start + 60)))" "4 4" ;;
    esac
    kill -0 "$ORD" 2>/dev/null || fail "ord ended"
    echo "ok   $CASE"
}
if [ "${1-}" = --in-container ]; then run_case "$2"; exit 0; fi

# ---------------------------------------------------------------- on the host
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SRC=${ORD_SRC_DIR:-$ROOT/ord}
IMAGE=${ORD_TEST_IMAGE:-pim-builder-ubuntu20.04-arm64}
docker image inspect "$IMAGE" > /dev/null 2>&1 || { echo "ord event copy: SKIP - no image $IMAGE (docker/build-image.sh)" >&2; exit 77; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/build"; cp "$SRC"/*.cpp "$SRC"/*.h "$SRC/Makefile" "$tmp/build/"; cp "${BASH_SOURCE[0]}" "$tmp/case.sh"
docker run --rm --init -u "$(id -u):$(id -g)" -v "$tmp/build:/build" "$IMAGE" make -C /build ord > "$tmp/build.log" 2>&1 \
    || { tail -n 20 "$tmp/build.log" >&2; echo "ord event copy: FAIL - ord does not build" >&2; exit 1; }

[ "$#" -gt 0 ] || read -r -d '' -a all <<< "$CASES" || true
[ "$#" -gt 0 ] && all=("$@")
for c in "${all[@]}"; do
    timeout 150 docker run --rm --init --network none --tmpfs /mnt/sd_cam:size=20m,mode=755 -v "$tmp/build:/build:ro" -v "$tmp/case.sh:/case.sh:ro" \
        "$IMAGE" bash /case.sh --in-container "$c" > "$tmp/$c.out" 2>&1 &
    echo "$!" > "$tmp/$c.pid"
done
bad=0
for c in "${all[@]}"; do
    wait "$(cat "$tmp/$c.pid")" || true
    if grep -x "ok   $c" "$tmp/$c.out"; then continue; fi
    bad=$((bad + 1)); tail -n 14 "$tmp/$c.out"
done
echo "ord event copy: $((${#all[@]} - bad)) of ${#all[@]} cases passed"
[ "$bad" -eq 0 ] || { echo "ord event copy: FAIL" >&2; exit 1; }
echo "ord event copy: PASS"
