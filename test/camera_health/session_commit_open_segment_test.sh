#!/usr/bin/env bash
# shellcheck disable=SC2034  # the names set below are read by the functions evaluated from the daemon script
# ProcessCompletedSessions (issue #316): a completion marker left by the previous app instance must not send a
# segment that the restarted app is still writing to the SD card.
#
# gstapp_restart in the middle of a minute leaves session_<minute>.all_done behind while the new app reopens the
# same file name.  The daemon used to copy the file at the next minute whatever its state, so the whole minute
# ended up without a moov box.
#
# A real process named gstApp holds the segment open here, because the daemon decides from /proc/<pid>/fd.
#
# COMMIT_DAEMON=<path> runs the same scenarios against another copy of the daemon script.  The pre-fix script
# fails the first scenario; with COMMIT_SKIP_OPEN=1 (only the behaviour that must not change) it passes:
#   git show f49f189:dist/pim/opt/pim/bin/chk_cam_operate.sh > /tmp/chk_old.sh
#   COMMIT_DAEMON=/tmp/chk_old.sh bash <this test>
set -uo pipefail  # no -e: the daemon runs without it and relies on ((n++))

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
DAEMON=${COMMIT_DAEMON:-$ROOT/dist/pim/opt/pim/bin/chk_cam_operate.sh}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pim-session-commit.XXXXXX")
REC=""
cleanup() { [ -z "$REC" ] || kill "$REC" 2>/dev/null || :; rm -rf "$WORK"; }
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; [ ! -f "$WORK/log" ] || sed 's/^/  log: /' "$WORK/log" >&2; exit 1; }

block=$(awk '
    /^(MovePartFile|session_still_recording|ProcessCompletedSessions)\(\) \{/ { p = 1 }
    p { print }
    p && /^}/ { p = 0 }
' "$DAEMON")
grep -q '^ProcessCompletedSessions() {' <<<"$block" || fail "could not extract ProcessCompletedSessions from $DAEMON"
# The daemon keeps its markers in /tmp; point them at the work directory.
eval "${block//\/tmp\/session_/$WORK/marks/session_}"

# --- what the functions read from the daemon -------------------------------------------
KEY=RST
tag=session_commit_open_segment_test
rec_time=60
tmp_path=$WORK/ram
sd_tmp_path=$WORK/sdtmp
final_path=$WORK/final
FINAL_HEARTBEAT_FILE=$WORK/heartbeat
PIM_CAMERA_RUNTIME_JSON=$WORK/absent.json
logger() { printf '%s\n' "${*: -1}" >> "$WORK/log"; }
sync() { :; }
apply_storage_mode_overrides() { :; }
_cam_runtime_app_into() { return 1; }  # no runtime document: the daemon falls back to gstApp

# The kernel names a script process after its file, so this one is found by `pgrep -x gstApp`.
cat > "$WORK/gstApp" <<'EOF'
#!/bin/bash
# $1 = segment to hold open, $2 = control prefix. Finishes the segment when "$2.close" appears, then stays alive.
exec 9> "$1"
echo mdat >&9
: > "$2.opened"
while [ ! -e "$2.close" ]; do sleep 0.02; done
echo moov >&9
exec 9>&-
: > "$2.closed"
while :; do sleep 0.2; done
EOF
chmod +x "$WORK/gstApp"

wait_for() { local i; for ((i = 0; i < 500; i++)); do [ ! -e "$1" ] || return 0; sleep 0.02; done; fail "timeout: $1"; }
fresh() {
    [ -z "$REC" ] || { kill "$REC" 2>/dev/null || :; wait "$REC" 2>/dev/null || :; REC=""; }
    rm -rf "$WORK/ram" "$WORK/sdtmp" "$WORK/final" "$WORK/marks" "$WORK"/ctl.* "$WORK/log"
    mkdir "$WORK/ram" "$WORK/sdtmp" "$WORK/final" "$WORK/marks"
}
record() { "$WORK/gstApp" "$WORK/ram/$1" "$WORK/ctl" & REC=$!; wait_for "$WORK/ctl.opened"; }
minute_ago() { date -d "-$1 minutes" '+%Y%m%d_%H%M'; }
marker() { printf '%s/marks/session_%s.all_done' "$WORK" "$1"; }
segment() { printf 'VD0001_%s00-ch%s.mp4' "$1" "$2"; }

if [ "${COMMIT_SKIP_OPEN:-0}" != 1 ]; then
    # 1. Marker from the previous instance, segment still open: nothing moves, the marker stays.
    fresh; ts=$(minute_ago 1)
    record "$(segment "$ts" 1).part"
    echo "mdat moov" > "$WORK/ram/$(segment "$ts" 0).part"
    echo sub > "$WORK/ram/VD0001_${ts}00-data.srt.part"
    : > "$(marker "$ts")"
    ProcessCompletedSessions
    [ -z "$(ls -A "$WORK/final")" ] || fail "moved while the app was still writing: $(ls "$WORK/final")"
    [ -e "$(marker "$ts")" ] || fail "marker dropped while the app was still writing"
    #    Once the app has closed it, the next pass moves the whole session with a complete segment.
    : > "$WORK/ctl.close"; wait_for "$WORK/ctl.closed"
    ProcessCompletedSessions
    grep -q moov "$WORK/final/$(segment "$ts" 1)" || fail "segment moved without its end"
    [ -e "$WORK/final/$(segment "$ts" 0)" ] || fail "other channel not moved"
    [ -e "$WORK/final/VD0001_${ts}00-data.srt" ] || fail "subtitle not moved"
    [ ! -e "$(marker "$ts")" ] || fail "marker left after the session was moved"
    echo "ok 1 open segment is deferred and moved complete"

    # 2. The limit is rec_time + 75 s from the start of the minute.  Set rec_time from the actual age, so that
    #    the limit falls 5 s after or 5 s before now.
    fresh; ts=$(minute_ago 5)
    age=$(( $(date +%s) - $(date -d "${ts:0:8} ${ts:9:2}:${ts:11:2}" +%s) ))
    record "$(segment "$ts" 0).part"; : > "$(marker "$ts")"
    rec_time=$((age - 70)); ProcessCompletedSessions
    [ -e "$(marker "$ts")" ] || fail "gave up 5 s before the limit"
    rec_time=$((age - 80)); ProcessCompletedSessions
    [ -e "$WORK/final/$(segment "$ts" 0)" ] || fail "a segment held past the limit never reaches the card"
    [ ! -e "$(marker "$ts")" ] || fail "marker left after the limit"
    rec_time=60
    echo "ok 2 the deferral ends at the limit"
fi

# 3. Restart late in the minute: the previous segment is closed and the app writes the next minute's name.
fresh; ts=$(minute_ago 1)
record "$(segment "$(minute_ago 0)" 0).part"
echo "mdat moov" > "$WORK/ram/$(segment "$ts" 0).part"; : > "$(marker "$ts")"
ProcessCompletedSessions
[ -e "$WORK/final/$(segment "$ts" 0)" ] || fail "closed segment held back by the next minute's segment"
[ ! -e "$(marker "$ts")" ] || fail "marker left"
echo "ok 3 a closed segment is moved while the next one is open"

# 4. No app: whatever is there is moved, as before.
fresh; ts=$(minute_ago 1)
echo mdat > "$WORK/ram/$(segment "$ts" 0).part"; : > "$(marker "$ts")"
ProcessCompletedSessions
[ -e "$WORK/final/$(segment "$ts" 0)" ] || fail "not moved without a running app"
echo "ok 4 without an app the session is moved"

# 5. The current minute stays postponed. Repeat if the minute changed underneath.
while :; do
    fresh; ts=$(minute_ago 0)
    echo "mdat moov" > "$WORK/ram/$(segment "$ts" 0).part"; : > "$(marker "$ts")"
    ProcessCompletedSessions
    [ "$ts" = "$(minute_ago 0)" ] && break
done
[ -z "$(ls -A "$WORK/final")" ] && [ -e "$(marker "$ts")" ] || fail "current minute was moved"
echo "ok 5 the current minute is postponed"

echo "PASS session_commit_open_segment_test"
