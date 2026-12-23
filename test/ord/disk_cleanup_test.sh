#!/usr/bin/env bash
# ORD's disk cleanup must count, move and delete recordings only (issue #322).
#
# It used to take the oldest files whatever they were: a note or a config file
# at the top of the SD card was deleted, recordings made under a former vehicle
# name were deleted without going through recycle, and one old file with a space
# or a non-ASCII name stopped the cleanup on every pass, so the card could fill.
#
# Scope: the real ord program, built from ord/ and run in a container on a small
# tmpfs at /mnt/sd_cam.  Every case gets its own container and they run at the
# same time (about half a minute in all).  It does not touch a board or a real card.
#
# usage: disk_cleanup_test.sh [case ...]      default: every case
#   ORD_TEST_IMAGE  build image with libjson-c and libhiredis (docker/build-image.sh makes the default one)
#   ORD_SRC_DIR     ord sources to test, e.g. an older revision as a control
set -euo pipefail

CASES="note_oldest former_vehicle vehicle_with_underscore former_muxer unsafe_name notes_not_counted
same_hour_note full_note_oldest full_unsafe_name full_only_notes event_other_oldest event_unsafe_name
event_same_minute_note event_odd_vehicle event_large_other plain_count plain_odd_vehicle plain_no_vehicle
plain_second_copy plain_full_second_copy plain_full_recycle plain_event plain_missing_folders"

# ---------------------------------------------------------------- in the container
SD=/mnt/sd_cam
fail() { echo "FAIL $CASE: $*"; exit 1; }
put() { head -c "${3:-1000}" /dev/zero > "$SD/$1"; touch -d "@$2" "$SD/$1"; }        # name, mtime, size
minute() {  # directory prefix+vehicle, hour, minute, mtime, size, video extension: one minute of a two-camera vehicle
    local n="$1_20261201_$2${3}00"
    put "$n-ch0.${6:-mp4}" "$4" "${5:-1000}"; put "$n-ch1.${6:-mp4}" "$(($4 + 1))" "${5:-1000}"; put "$n-data.srt" "$(($4 + 2))" 1000
}
T0=1796000000
hour() { local m; for m in 00 01 02; do minute "$1" "$2" "$m" $((T0 + 10#$2 * 3600 + 10#$m * 60)) "${3:-1000}" "${4:-mp4}"; done; }  # 9 files
top() { find "$SD" -maxdepth 1 -type f -name "$1" | wc -l; }
in_event() { find "$SD/event" -maxdepth 1 -type f -name "$1" | wc -l; }
recycled() { find "$SD/recycle" -type f -name "$1" 2>/dev/null | wc -l; }
names() { find "$1" -maxdepth 1 -type f -printf '%f ' | head -c 600; }
want() { [ "$2" = "$3" ] || fail "$1: got $2, want $3 | top: $(names "$SD")| recycle: $(recycled '*') | event: $(names "$SD/event")"; }

start() {   # vehicle, file limit, use limit %, event limit %
    mkdir -p /run/pim-camera/config
    if [ "$CASE" = plain_missing_folders ]; then rmdir "$SD/event"; else mkdir -p "$SD/event" "$SD/recycle"; fi
    cat > /run/pim-camera/config/pim_runtime.json <<EOF
{"VHL_CAM": {"vhl_name": "$1", "recording_time": 1, "event_storage_size": $4, "event_auto_remove": true, "muxer": "mp4", "tmp_path": "/tmp",
  "i2c1": {"ch2": {"enable": false}, "ch3": {"enable": false}}, "i2c2": {"ch0": {"enable": true}, "ch1": {"enable": true}}},
 "ORD": {"disk_manage": true, "disk_limit_file": $2, "disk_limit_per": $3, "disk_manage_period": 1, "debug_level": 7, "log_level": 0, "port_num": 10007},
 "VCM": {"srt_enable": true}}
EOF
    /build/ord > /tmp/ord.log 2>&1 &
    ORD=$!
}
passes() {  # wait until the cleanup loop has finished $1 passes; each pass starts with this line
    local i
    for i in $(seq 1 1100); do
        [ "$(grep -c "$SD : .*GB, " /tmp/ord.log)" -gt "$1" ] && return 0
        kill -0 "$ORD" 2>/dev/null || { tail -n 5 /tmp/ord.log; fail "ord ended"; }
        sleep 0.1
    done
    tail -n 5 /tmp/ord.log; fail "cleanup did not reach pass $1"
}

run_case() {
    CASE=$1
    mkdir -p "$SD/event"
    case $CASE in
    note_oldest)            # three files that are not recordings are the oldest; the last one has an impossible date
        put site-notes.txt $T0; put config.json $((T0 + 1)); put VD3001_20269999_999999-ch0.mp4 $((T0 + 2))
        hour VD3001 10; hour VD3001 11; start VD3001 10 95 50; passes 2
        want "notes kept" "$(top site-notes.txt) $(top config.json) $(top 'VD3001_20269999*')" "1 1 1"
        want "oldest hour recycled" "$(recycled 'VD3001_20261201_10*') $(top 'VD3001_20261201_1*')" "9 9"
        grep -q "3 files in $SD are not recordings" /tmp/ord.log || fail "kept files are not logged" ;;
    former_vehicle)         # recordings of a former vehicle name go through recycle like the current ones
        hour OLD-7 10; hour VD3001 11; start VD3001 10 95 50; passes 2
        want "recycled, not deleted" "$(recycled 'OLD-7_*') $(top 'OLD-7_*') $(top 'VD3001_*')" "9 0 9" ;;
    vehicle_with_underscore)
        hour VD_3001 10; hour VD_3001 11; start VD_3001 10 95 50; passes 2
        want "recycled, not deleted" "$(recycled 'VD_3001_20261201_10*') $(top 'VD_3001_*')" "9 9" ;;
    former_muxer)           # recorded as .ts before the container format was changed to mp4
        hour VD3001 10 1000 ts; hour VD3001 11; start VD3001 10 95 50; passes 2
        want "recycled, not deleted" "$(recycled 'VD3001_20261201_10*') $(top 'VD3001_*')" "9 9" ;;
    unsafe_name)            # used to stop the cleanup on every pass
        put '현장 메모.txt' $T0; put 'a b.txt' $((T0 + 1)); put $'x\nVD3001_20261130_090000-ch0.txt' $((T0 + 2)); hour VD3001 10; hour VD3001 11; start VD3001 10 95 50; passes 2
        want "cleanup went on" "$(recycled 'VD3001_20261201_10*') $(top 'VD3001_*')" "9 9"
        want "all three files kept" "$(find "$SD" -maxdepth 1 -name '*.txt' -printf x)" xxx ;;
    notes_not_counted)      # 12 other files must not push 9 recordings over a limit of 10
        for i in $(seq 1 12); do put "note$i.txt" $((T0 + i)); done; hour VD3001 10; start VD3001 10 95 50; passes 2
        want "nothing removed" "$(top 'note*') $(top 'VD3001_*') $(recycled '*')" "12 9 0" ;;
    same_hour_note)         # a report that carries the hour in its name stays when that hour is recycled
        hour VD3001 10; hour VD3001 11; put report_20261201_10.txt $((T0 + 90000)); put my_20261201_100000.txt $((T0 + 90001)); put -n_20261201_10.txt $((T0 + 90002))
        put old_20261201_100000-ch0.mp4.backup.1 $((T0 + 90003)); start VD3001 10 95 50; passes 2
        want "reports kept" "$(top 'report_*') $(top 'my_*') $(top '-n_*') $(top '*.backup.1') $(recycled '*.txt')" "1 1 1 1 0"
        want "hour recycled" "$(recycled 'VD3001_20261201_10*') $(top 'VD3001_*')" "9 9" ;;
    full_note_oldest)       # over the use limit with an empty recycle: the oldest recording goes, not the note
        put site-notes.txt $T0 6000000; hour VD3001 10 4000000; hour VD3001 11 4000000; start VD3001 1000 50 90; passes 2
        want "note kept" "$(top site-notes.txt)" 1
        want "only the oldest recording gone" "$(top VD3001_20261201_100000-ch0.mp4) $(top 'VD3001_*')" "0 17" ;;
    full_unsafe_name)
        put '현장 메모.txt' $T0 6000000; hour VD3001 10 4000000; hour VD3001 11 4000000; start VD3001 1000 50 90; passes 2
        want "file kept" "$(top '*.txt')" 1
        want "only the oldest recording gone" "$(top VD3001_20261201_100000-ch0.mp4) $(top 'VD3001_*')" "0 17" ;;
    full_only_notes)        # nothing it may delete: keep every file and keep running
        for i in 1 2 3 4 5 6 7; do put "note$i.bak" $((T0 + i)) 8000000; done; start VD3001 1000 50 90; passes 2
        want "all kept" "$(top 'note*.bak')" 7 ;;
    event_other_oldest)     # another program keeps its own files in the event folder
        put event/journal.wt $T0 1000000; put event/clip_20261201_090000.mp4 $((T0 + 1)); hour event/evt_VD3001 10 2000000; start VD3001 1000 95 10; passes 2
        want "other files kept" "$(in_event journal.wt) $(in_event 'clip_*')" "1 1"
        want "oldest event minute gone" "$(in_event 'evt_VD3001_20261201_1000*') $(in_event 'evt_VD3001_20261201_1002*')" "0 3" ;;
    event_unsafe_name)
        put 'event/사건 기록.txt' $T0 1000000; hour event/evt_VD3001 10 2000000; start VD3001 1000 95 10; passes 2
        want "other file kept" "$(in_event '*.txt')" 1
        want "oldest event minute gone" "$(in_event 'evt_VD3001_20261201_1000*') $(in_event 'evt_VD3001_20261201_1002*')" "0 3" ;;
    event_same_minute_note)
        hour event/evt_VD3001 10 2000000; put event/evt_VD3001_20261201_1000-note.txt $((T0 + 90000)); start VD3001 1000 95 10; passes 2
        want "note kept" "$(in_event '*-note.txt')" 1
        want "oldest event minute gone" "$(in_event 'evt_VD3001_20261201_1000*.mp4')" 0 ;;
    event_odd_vehicle)
        hour "event/evt_호이 1's" 10 2000000; start "호이 1's" 1000 95 10; passes 2
        want "oldest event minute gone" "$(in_event 'evt_*_20261201_1000*') $(in_event 'evt_*_20261201_1002*')" "0 3" ;;
    event_large_other)      # the event limit is for recordings; another program's data must not push them out
        put event/journal.wt $T0 20000000; hour event/evt_VD3001 10 500000; start VD3001 1000 95 10; passes 2
        want "nothing removed" "$(in_event journal.wt) $(in_event 'evt_*')" "1 9" ;;
    # The cases below hold before and after the change.
    plain_count)
        hour VD3001 10; hour VD3001 11; put "VD3001_20261201_100300-vib.bin" $((T0 + 36200)); start VD3001 10 95 50; passes 2
        want "oldest hour recycled" "$(recycled 'VD3001_20261201_10*') $(top 'VD3001_*')" "10 9"
        want "hour folder" "$(ls "$SD/recycle")" 20261201_10 ;;
    plain_odd_vehicle)      # the vehicle name comes from the settings and may hold anything but a slash
        hour "호이 1's" 10; hour "호이 1's" 11; start "호이 1's" 10 95 50; passes 2
        want "oldest hour recycled" "$(recycled '*_20261201_10*') $(top '*_20261201_11*')" "9 9" ;;
    plain_no_vehicle)
        hour "" 10; hour "" 11; start "" 10 95 50; passes 2
        want "oldest hour recycled" "$(recycled '_20261201_10*') $(top '_20261201_11*')" "9 9" ;;
    plain_second_copy)      # chk_cam_operate.sh gives a recording whose name is taken a suffix: .ramdup.<seconds>
        hour VD3001 10; for i in 0 1 2; do put "VD3001_20261201_100${i}00-ch0.mp4.ramdup.179603600$i" $((T0 + 36000 + i * 60)); done
        hour VD3001 11; start VD3001 10 95 50; passes 2
        want "recycled with its hour" "$(recycled '*.ramdup.*') $(recycled 'VD3001_20261201_10*') $(top 'VD3001_*')" "3 12 9" ;;
    plain_full_second_copy)
        for i in 0 1 2 3 4 5 6; do put "VD3001_20261201_100${i}00-ch0.mp4.ramdup.179603600$i" $((T0 + 36000 + i * 60)) 8000000; done
        minute VD3001 11 00 $((T0 + 39600)); start VD3001 1000 50 90; passes 2
        want "oldest copy gone, recordings kept" "$(top '*.ramdup.*') $(top 'VD3001_20261201_11*')" "6 3" ;;
    plain_full_recycle)
        mkdir -p "$SD/recycle/20261130_09" "$SD/recycle/20261130_10"
        put recycle/20261130_09/VD3001_20261130_090000-ch0.mp4 $T0 30000000; put recycle/20261130_10/VD3001_20261130_100000-ch0.mp4 $T0 10000000
        hour VD3001 11 4000000; start VD3001 1000 50 90; passes 2
        want "oldest recycle hour gone" "$(ls "$SD/recycle") $(top 'VD3001_*')" "20261130_10 9" ;;
    plain_event)
        minute event/evt_VD3001 10 00 $((T0 + 36000)) 2000000; put event/evt_VD3001_20261201_100000_rmsMax_1.2-vib.bin $((T0 + 36005))
        put event/evt_VD3001_20261201_100000-ch0.mp4.ramdup.1796036009 $((T0 + 36006)); hour event/evt_VD3001 11 1500000; start VD3001 1000 95 10; passes 1
        want "oldest event minute gone" "$(in_event 'evt_VD3001_20261201_10*') $(in_event 'evt_VD3001_20261201_11*')" "0 9" ;;
    plain_missing_folders)
        hour VD3001 10; hour VD3001 11; start VD3001 10 95 50; passes 1; rmdir "$SD/event"; passes 2      # gone at the start and again while it runs
        want "folders made, oldest hour recycled" "$(recycled 'VD3001_20261201_10*') $(find "$SD" -maxdepth 1 -name event -type d | wc -l)" "9 1" ;;
    *) fail "unknown case" ;;
    esac
    kill -0 "$ORD" 2>/dev/null || fail "ord ended"
    echo "ok   $CASE"
}
if [ "${1-}" = --in-container ]; then run_case "$2"; exit 0; fi

# ---------------------------------------------------------------- on the host
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SRC=${ORD_SRC_DIR:-$ROOT/ord}
IMAGE=${ORD_TEST_IMAGE:-pim-builder-ubuntu20.04-arm64}
docker image inspect "$IMAGE" > /dev/null 2>&1 || { echo "ord disk cleanup: SKIP - no image $IMAGE (docker/build-image.sh)" >&2; exit 77; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/build"; cp "$SRC"/*.cpp "$SRC"/*.h "$SRC/Makefile" "$tmp/build/"; cp "${BASH_SOURCE[0]}" "$tmp/case.sh"
docker run --rm --init -u "$(id -u):$(id -g)" -v "$tmp/build:/build" "$IMAGE" make -C /build ord > "$tmp/build.log" 2>&1 \
    || { tail -n 20 "$tmp/build.log" >&2; echo "ord disk cleanup: FAIL - ord does not build" >&2; exit 1; }

[ "$#" -gt 0 ] || read -r -d '' -a all <<< "$CASES" || true
[ "$#" -gt 0 ] && all=("$@")
for c in "${all[@]}"; do
    timeout 150 docker run --rm --init --network none --tmpfs /mnt/sd_cam:size=100m,mode=755 -v "$tmp/build:/build:ro" -v "$tmp/case.sh:/case.sh:ro" \
        "$IMAGE" bash /case.sh --in-container "$c" > "$tmp/$c.out" 2>&1 &
    echo "$!" > "$tmp/$c.pid"
done
bad=0
for c in "${all[@]}"; do
    wait "$(cat "$tmp/$c.pid")" || true
    if grep -x "ok   $c" "$tmp/$c.out"; then continue; fi
    bad=$((bad + 1)); tail -n 6 "$tmp/$c.out"
done
echo "ord disk cleanup: $((${#all[@]} - bad)) of ${#all[@]} cases passed"
[ "$bad" -eq 0 ] || { echo "ord disk cleanup: FAIL" >&2; exit 1; }
echo "ord disk cleanup: PASS"
