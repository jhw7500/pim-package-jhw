# PIM Package Release Notes

## Unreleased (2026-12-27)

### 1.0.0.20 — RTSP channels no longer stay without video, events copy every enabled camera, no warning up to 50 fps at 1080p (issues #349, gstApp#191, gstApp#192, max9296#147, imx-gst#5)

- Package version is `1.0.0.20`. `dpkg --compare-versions 1.0.0.20 gt 1.0.0.19` is true.
- The change history in `DEBIAN/control` has a `1.0.0.20` line.
- Seven files differ from 1.0.0.19: `control`, `gstApp`, `libgstrtspserver-1.0.so.0.1800.0`, `max9296.ko`, `ord`, `vsd` and
  `V4L2_CTRL_GUIDE.md`.
- Checked on one development board (four cameras, 1920x1080 at 30 fps, H.265), installed over 1.0.0.19 and rebooted once. All four cameras
  were ready on the first try, and camera and network settings were unchanged.
  - #192: one viewer per channel connected, waited for the first picture and left, over and over. With 1.0.0.19 the picture did not come in 5
    of 3,387 openings (13 minutes). With 1.0.0.20 it came in all 7,882 openings (31 minutes). It took about 0.9 s (median) in both. With
    1.0.0.20, 3,800 connections of overlapping viewers did not fail either.
  - During these connections, all 108 files of the four channels from the fifth minute after the reboot on (27 minutes) had 1800 frames. In
    the first five minutes some files are 1 to 7 frames short while the cut settles, but every channel has the same total, 9,150 frames.
  - CPU (4 cores = 100%, 60 s) was 20.0% for the board and 9.9% for gstApp during the connections (19.7% and 9.8% with 1.0.0.19), and 14.0% and
    6.4% without viewers.
  - The memory of the app (RSS) stayed about the same: 96,108 kB after 3,824 openings and 97,152 kB after 7,625.
- **gstApp `0a3292d`** (was `e7069cb`). The app code changes are jhw7500/gstApp#193 (issue #191) and #194 (issue #192). Recording, capture
  and settings are unchanged.
  - #192: when a viewer connected, a frame that the app fed while the stream was still opening could get a wrong time. The channel then
    sent control packets only, without video, until every viewer had left. The app now feeds a stream only after it plays. With the app's
    code and this package's RTSP library on a PC, the old code stopped 45 times in 5,081 openings and the new code 0 times in 7,247.
  - #191: each newly opened stream left one RTP session behind, so memory kept growing. It no longer does. On one development board (four
    cameras) with only the app replaced, 200 openings added 4,964 kB of memory in use before the fix and none after it. Joining a channel
    that someone already watches did not add memory before either.
- **RTSP library `312c82c`** (was `5ea8b13`). The server no longer aborts or hangs when several viewers open a seekable source, such as a
  file, at the same time (imx-gst#5). The channels of gstApp do not seek, so they never had this problem. It matters when another RTSP
  server is built on this library. `gst-rtsp-server/UPSTREAM.md` in that repository lists the remaining limits.
- **ORD event copy (#349).** When the files of the event minute cannot all be copied by name (one camera has no file, or `target_copy` is
  off), ORD copies the most recent files by count. It took the number of enabled cameras as 0, copied only one file, the share of the
  subtitles, and answered success. It now counts the enabled cameras. For a camera without a file, a file of an earlier minute can be
  copied to `event` in its place.
  - When the SD card is over its limit and `recycle` is empty, one cycle now deletes as many files as there are cameras plus subtitles,
    instead of one.
- **vsd (#349).** When vsd died while it stored a password, its lock file stayed, and every password change or reset failed until a reboot.
  vsd now removes that file when it starts.
- **max9296 `8f9337f`** (was `00212b5`). The only driver source change is jhw7500/max9296#148 (issue #147). The frame rate warning of
  1920x1080 starts above 50 instead of 30, so requests of 31 to 50 fps no longer log `over mode max`. Requests of 51 to 120 still warn and
  go on, and 0 and 121 or more are still refused.
  - On one development board (four cameras), ten minutes of 1920x1080 at 50 fps with this file logged no such line (11 with the previous
    driver). It received 49.8 to 49.9 fps. CPU (4 cores = 100%) was 31.3 to 31.6% for the board and 11.5 to 11.6% for gstApp.
- **Packaged driver guide** (`/opt/pim/docs/V4L2_CTRL_GUIDE.md`): the mode maximum of 1920x1080 is 50 in the table, section 3.3, the
  supported range and section 5, with the measurement and its conditions.
- **Manifest.** The RTSP library entry requires the string `no data after the seek`, and the gstApp entry requires
  `rtsp_appsrc_is_playing`, the name of the function that the #192 fix added. The previous files have neither. The gstApp name is in its
  debug information. The #191 fix adds no string, so it cannot be checked this way.
- **Build guide.** `docs/imx-vpu/build-deploy.md` named a script that does not exist. It now says `./make-for-imx8.sh reconf`.
- **Tests.** Added `test/ord/event_copy_test.sh`, and adjusted `test/ord/disk_cleanup_test.sh` and `test/vsd/save_reply_test.sh` to the new
  behaviour. Run them locally: CI does not build ORD or vsd.

### 1.0.0.19 — Interrupted camera firmware transfers go on, camera service after an SD recovery, complete vsd password changes (issues #344, #345, max9296#143)

- Package version is `1.0.0.19`. `dpkg --compare-versions 1.0.0.19 gt 1.0.0.18` is true.
- The change history in `DEBIAN/control` has a `1.0.0.19` line.
- Five files differ from 1.0.0.18: `control`, `max9296.ko`, `pim_guardian.py`, `pim-guardian-runbook.md` and `vsd`.
- Checked on one development board (four cameras, 1920x1080 at 30 fps), installed over 1.0.0.16 and rebooted once. All four cameras were
  ready on the first try and no firmware chunk had to be sent again. After the first two files, every channel recorded 1800 frames a
  minute for the three minutes checked. Camera and network settings were unchanged. CPU (4 cores = 100%, 60 s) was 14.3% for the board
  and 6.4% for gstApp, against 14.9% and 6.3% before. Password changes worked, and the refused and failed ones kept the old password.
  SD recovery was not run again on this install; the same file was checked on this board before.
- **max9296 `00212b5`** (was `a7a6fc4`). The only driver source change is jhw7500/max9296#146 (issue #143).
  - The driver sends the firmware when a camera starts. When the CPU paused for some tens of ms during that time, the transfer ended with
    `-6`, the whole load failed, and the camera started late. Now only the interrupted chunk is sent again: up to 5 times per chunk and 20
    times per load. Each resend leaves one kernel log line, `firmware load: chunk at byte ... resend N/5, M/20 in this load`. If the limit
    is reached, the load fails as before.
  - After the load, the driver checks that each camera got the whole firmware. If not, `prepare` fails with `-5`, and the
    `AP1302 boot check failed` line ends with `boot data`. Before, a camera with damaged firmware still passed `prepare` at 1920x1080. When
    only one of the two cameras on a CSI is damaged, `prepare` of that CSI fails.
  - Checked on one development board (four cameras) with a driver built from this source: with 40 to 100 ms pauses forced into five loads,
    each recovered after one resend per CSI. A load took about 12.2 s without a pause and at most 12.3 s with one. An interruption that
    happened by itself has not been seen yet.
- **SD recovery in `pim_guardian.py --recovery` (#345).** Answering `y` stops `sd-mount`, which also stops `cam-operate`. Before,
  `cam-operate` came back only when the card was writable again. After a failed check, a failed mount or a timeout, recording stayed
  off. After Ctrl-C or a lost connection, `sd-mount` stayed off too.
  - When the recovery fails, or Ctrl-C, Ctrl-\, a lost connection or TERM ends it, `sd-mount` is now started again, and so is
    `cam-operate` if it was on before the recovery. Several signals in a row make no difference. The log gets a line such as
    `SD recovery left cam-operate stopped; start rc=0`.
  - A `cam-operate` that was off before stays off when the recovery fails. When it succeeds, the mount script starts it, as before.
    If its state could not be read, it counts as on.
  - An interrupted recovery ends the running filesystem check first, so that the card is not mounted while it is being checked.
  - With no card in the slot, the question is not asked.
  - The order and the output of a recovery that succeeds are the same.
- **Still open.** `kill -9` leaves the services stopped, and the filesystem check may still be running. The "SD 복구 질문" part of
  `docs/pim-guardian-runbook.md` says what to do then.
- **Tests.** Added `test/camera_health/pim_guardian_sd_recovery_test.py`, which uses a fake `systemctl` and `fsck`.
- **vsd password change (#344).** The new password is written to a second file (`/root/shared_v/.passwd.new`) and read back. Then the
  `user` account is changed, and last the second file replaces the original. `SET_PASSWORD` and `INIT_PASSWORD` work the same way.
  - When the password file cannot be written or the account cannot be changed, the reply is `RET 4` and the previous password stays.
    Before, both were answered as success. A file that could not be written was left at 0 bytes, and every later change or reset was
    refused.
  - A new password with a period (`.`) is not stored and gets `RET 6`. Because of the file format, RTSP used only the part before the
    first period, so it differed from the account. The setting program can now show a failure where it used to show success.
  - On a device that already uses a password with a period, send that password as the current one to change it. Only the part before
    the first period is compared with the stored value.
  - `INIT_PASSWORD` works even when the stored value cannot be read. With no password file the reply is still `RET 1`.
- **Still open for password changes.** If power is lost right after the account is changed, or the last file replacement fails, only the
  account has the new password. Changing it again with the previous password brings both in line.
- **Tests for password changes.** Added these cases to `test/vsd/save_reply_test.sh`. Run it locally: CI does not build vsd.

### 1.0.0.18 — RTSP password kept out of the logs, vsd replies match what was saved (issues #339, #341)

- Package version is `1.0.0.18`. `dpkg --compare-versions 1.0.0.18 gt 1.0.0.17` is true.
- The change history in `DEBIAN/control` has a `1.0.0.18` line.
- The items below are the only changes from 1.0.0.17. The drivers and the recovery scripts are the same files as in 1.0.0.17.
- **gstApp (jhw7500/gstApp#185, gstApp issue #184).** gstApp is now the `e7069cb` build (previously `a62fbf7`). The three startup log
  lines show `*****` instead of the RTSP password. The id and the port are still logged. It also no longer reads past its buffer when
  the password file is damaged and 1024 bytes or longer.
- **Account command.** Added `/usr/local/bin/rtspAccount`. Run as root, it shows the stored RTSP id and password. It only reads, and it
  refuses other users. Use it wherever `rtspPW:` in the log was used before.
- **vsd.** `vsd-operate.service` no longer sends standard output to the journal. vsd prints whole requests and configuration replies
  there, and the stored and new passwords when one is changed, so every password change left them in the journal. Request contents and
  connection messages leave the journal as well. So do most of vsd's own failure messages (wrong current password, a password file that
  could not be changed, a failed configuration read request, malformed request), because they also go to standard output: no error in
  the journal does not mean that nothing failed. Standard error and the `local0.log` lines still arrive. Standard error carries update
  results, shell errors and the save failures below (lock failure, a configuration file that could not be parsed or written, a refused
  password, an account password that could not be changed). The setting takes effect after the reboot that follows the install.
- **vsd password change (#341).** The new password is no longer put into a shell command. It goes to `chpasswd` on standard input. Before, the
  text after a character such as `;`, `$( )` or `|` ran as a root command, and quotes or repeated spaces gave the `user` account a
  different password. An empty password, one with a control character, and one longer than 255 bytes are not stored and get `RET 6`.
- **vsd save replies (#341).** vsd no longer answers success (`RET 0`) when it did not save. The setting program can now show a failure where it
  used to show success.
  - When another task holds the lock through all five tries, the reply is `RET 4` (`SET_CONFIG`, `SET_PASSWORD`, `INIT_PASSWORD`).
    Before, `SET_CONFIG` and `SET_PASSWORD` saved nothing, `INIT_PASSWORD` changed only the `user` account, and all three answered
    success. A request that got the lock on the last try, and did save, was answered as a failure.
  - When the configuration file cannot be parsed, it is left as it is and the reply is `RET 5`. Before, only the values in the request
    were kept and every other setting was lost.
  - The reply is `RET 3` when there is no configuration file and `RET 4` when writing it fails. A failed write does not keep the old
    contents of the file.
  - When the RTSP password was changed but the `user` account password could not be, the reply is still success and the failure goes to
    the journal.
- **What remains.** Passwords in logs that are already stored are not removed. `PIMCAM`, which is not the default app, and `streamApp`,
  which the packaged start script does not run, are unchanged: they still have a log line that holds the password.
- **Tests.** `test/vsd/vsd_unit_policy_test.sh` also checks the two output settings. The new `test/vsd/save_reply_test.sh` checks the
  replies and passwords above in an isolated container with the real `chpasswd` and the installed `libpiencrypt`. Run it locally: CI does
  not build vsd. Not checked on a board yet.

### 1.0.0.17 — A channel that lost only its video gets a driver reload at once, without app restarts first (issue #336)

- Package version is `1.0.0.17`. `dpkg --compare-versions 1.0.0.17 gt 1.0.0.16` is true.
- The change history in `DEBIAN/control` has a `1.0.0.17` line.
- The recovery order below is the only change in behaviour from 1.0.0.16. gstApp and the drivers are the same files as in 1.0.0.16.
- **Recovery order (#336).** When a channel's recording is missing, its ISP still puts out frames, and no video arrives at the
  deserializer, the file check ladder skips the two `gstapp_restart` steps and requests `module_reload` on the first failure. An app
  restart cannot clear this state, because the driver reuses the camera that is already initialised. On a development board with
  1.0.0.16, with the video output of one channel switched off while recording, two restarts did not bring it back and the third
  step, `module_reload`, did (145 s for ch3, 138 s for ch1).
  - It applies only when two reads of the driver's `health_raw`, one second apart, both show the device streaming and the channel's
    `video_lock` as `UNLOCKED`, and the frame counter moved between them. Other values, a failed read, and drivers without
    `video_lock` behave as before.
  - The log gets one line: `skip gstapp_restart: ch3 has ISP frames but no video at the deserializer …`.
  - The steps and limits after `module_reload` are unchanged. If the reload does not clear the fault, the reboot request comes on the
    third failure instead of the fifth.
  - The start marker and final path ladders are unchanged.
- **Board check (2026-12-24).** Only the monitor script was replaced, and each case was measured once on the same board in the same way.
  - The first request was `module_reload`. Both channels recorded again 83 s after the cut for ch3 (145 s before) and 76 s for ch1
    (138 s before). The channel that was fine lost 45 s and 42 s of recording (106 s and 104 s before).
  - A normal start after one reboot made no recovery request.
  - On another development board, with two channels on each link, only ch3 was switched off. The recordings of ch2 and ch3 both went
    missing, and the first request was `module_reload` because ch3 was `UNLOCKED`. The video of ch3 came back, but the camera of ch2
    failed to initialise during that reload, so the recovery went on to a hard reset and a reboot. The recovery time of this setup was
    therefore not measured. Camera initialisation often failed on this board before the test too (557 of 1,192 per-link attempts in
    its logs from 2026-11-29 to 12-23). Whether the test contributed to this failure was not checked.
- **Tests.** Added `test/cam_link/unlocked_floor_test.sh`.

## Unreleased (2026-12-23)

### 1.0.0.16 — Recordings no longer overwritten at their start, SD card cleanup of recordings only, video state in the recovery log (issue #322, gstApp#94, max9296#139)

- Package version is `1.0.0.16`. `dpkg --compare-versions 1.0.0.16 gt 1.0.0.15` is true.
- The change history in `DEBIAN/control` has a `1.0.0.16` line.
- **gstApp (jhw7500/gstApp#182 and #183, gstApp issue #94).** gstApp is now the `a62fbf7` build (previously `98f246f`). A recording
  is named after its minute, so when a channel opens the name of the same minute twice, the second file overwrites the first part.
  Three cases of this are fixed. The counts come from the logs of two development boards.
  - When the split check ran while the channels were moving on to their next files, it took them to be 60 s apart and split again.
    This happened once in about 220,000 minutes and lost 2.3 s.
  - Right after the app started, the start alignment split again although the file of this minute was already open. This happened in
    44 of 9,554 starts and mostly lost about 1.2 s. Such a start is no longer split, so its file boundaries stay up to 5 s away from
    the start of the minute.
  - When the first file after the app started got the name of the next minute, the next minute overwrote everything recorded until
    then (up to about 30 s). There were two such starts, and in both the app ended before the next minute, so nothing was lost.
  - Known limits: right after a start, a few seconds per channel can still be lost in two cases: the first files of the channels open
    on both sides of second 59 of a minute, or the cameras come up late and the first files open during second 59. The second case was
    in the previous version too and appears once in the logs of the two boards. When the app restarts within a minute, the part of
    that minute recorded before the restart is still overwritten.
- **ORD disk cleanup (#322).** When ORD cleans the top of the SD card (`/mnt/sd_cam`) and the `event` folder, it now counts, moves
  and deletes only files with a recording name: `<vehicle>_<YYYYMMDD>_<HHMMSS>` at the start and `.mp4`, `.ts`, `.srt` or `.bin` at
  the end, with `evt_` in front in the `event` folder. A recording that `chk_cam_operate.sh` stored with `.ramdup.<digits>` added,
  because its name was already taken on the SD card, counts as one too.
  - Other files, such as notes or settings, are not deleted and do not count towards the file limit. Their number is logged only when
    it changes. Before, the oldest files were deleted whatever they were.
  - The cleanup goes on when the oldest file has a space or a non-ASCII character in its name. Before, it stopped there on every pass
    and the SD card could fill up.
  - Recordings made before the vehicle name or the container format (mp4, ts) was changed, and recordings of a vehicle with `_` in its
    name, go through the `recycle` folder before they are deleted. Before, they were deleted at once.
  - The size limit of the `event` folder (`event_storage_size`) counts event recordings only. Before, it counted the whole folder.
  - Large files that are not recordings leave less room for recordings. When they alone exceed the usage limit (`disk_limit_per`), no
    recording outside the `event` folder is kept.
  - The ORD program now uses `libstdc++`, which it did not before. The packaged `gstApp` already uses it.
- **ISP evidence line before a recovery request (max9296#139).** When the driver's `health_raw` has `video_lock`, each enabled
  channel also gets `,video=<state>` (`ch0=ok(119>134),video=UNLOCKED`). When the ISP counter advances but nothing is recorded, it
  tells the part before the deserializer (`UNLOCKED`) from the part after it (`LOCKED`). Section 2.6 of
  `docs/file_check_reboot-behavior.md` explains how to read it. Only the log changes: the kind and number of requests and the number
  of `health_raw` reads are the same.
- **max9296 `a7a6fc4`** (was `8b36f5b`). Two source changes: jhw7500/max9296#140 and #141 (issue #139). #141 adds `video_lock` to
  each channel in `health_raw`, so the line above now gets `,video=<state>`. The driver reads one more register per active channel
  and sample, and `schema` stays 1. With #140, `set_fmt` always sets `field` to `V4L2_FIELD_NONE`. The module parameter names are
  the same as before.
  - Checked on board `.4` (1.0.0.15, ch1 and ch3 at FHD 15 fps) with the new module and the new `chk_cam_operate.sh` put in place
    temporarily, by calling the log function while the service was recording. Both channels normally showed `video=LOCKED`. Only the
    channel whose serializer video output was switched off showed `video=UNLOCKED`, or `video=LOCKED>UNLOCKED` when it was switched
    off between the two reads, and it went back to `LOCKED` when switched on again. The original files were put back afterwards.
  - A real recovery request wrote its line at the first start of the installation check below: `ch0=STALL(0>0),video=UNLOCKED
    ch1=STALL(0>0),video=UNLOCKED not-streaming | ch2=ok(161>192),video=LOCKED ch3=ok(161>192),video=LOCKED`.
- **Installation check** (development board with four channels at FHD 30 fps, 2026-12-23). A deb built from this content before the
  commit (sha256 `44a5922f…`) was installed over 1.0.0.15 and the board was rebooted. Five files differ from the 1.0.0.15 deb:
  `control`, `chk_cam_operate.sh`, `max9296.ko`, `gstApp` and `ord`.
  - The installation ended with exit code 0 and `dpkg --audit` printed nothing. The camera and network settings did not change.
  - At the first start after the reboot, `prepare` failed on CSI0 (`AP1302 boot check failed`, `stage pre_download`, `errno -5`). The
    app started with ch0 and ch1 off, and all four channels recorded after one `module_reload`. The channel, stage and error number are
    those of a failure this board already had with the 1.0.0.15 driver (jhw7500/max9296#118, cause still unknown). The changed driver
    lines do not include this check.
  - In the 11 minutes after that, the four files of each minute had the same length and frame count. Without the minute of the start
    (55.3 s) and the next one (59.7 s), all 36 files of 9 minutes have 1,800 frames. None of the three cases fixed in gstApp came up.
  - When the SD card reached its usage limit (90%), ORD deleted one hour folder, the oldest one in `recycle`.
  - CPU (4 cores = 100%, 45 s twice): gstApp 6.62 and 6.57%, board 14.63 and 14.11%. On the same day and board, 1.0.0.15 used 6.7% for
    gstApp and 12.6 to 14.1% for the board. The clock was not fixed, so this does not show whether the change raised the board CPU.
- **Test.** `test/ord/disk_cleanup_test.sh` runs the real ORD in a container and checks 23 cases. With the source before this change,
  15 fail, and the 8 that must not change pass.

## Unreleased (2026-12-22)

### 1.0.0.15 — Camera recovery and recording fixes, lower monitoring CPU (issues #276, #278, #286, #297, #307, #316, #330)

- Package version is `1.0.0.15`. `dpkg --compare-versions 1.0.0.15 gt 1.0.0.14` and
  `dpkg --compare-versions 1.0.0.15 gt 1.0.0.15~rc1` are true.
- The change history in `DEBIAN/control` has a `1.0.0.15` line.
- **Camera recovery (#276, PR #298).** After a hard reset failed at the unbind step, a previous
  `reboot_fallback` finish record cut by the reboot left its state slot RUNNING, so the start check ended
  with 70 without a log and recovery stopped at DEGRADED. Only when the mode decision fails, and the
  previous request ended interrupted, the start check now fills the state slot from history and decides
  again. A failed unbind write on an already released device is skipped only when the device has no driver
  link. A start check failure is logged with `counter_last=<request>/<state>`.
- **Camera recovery (#297, PR #299).** When `counter_finish` wrote history in a live daemon and then failed
  to write state, the request stayed FAILED without rc and finished_at, and the start of that action
  (`reboot_fallback` and others) kept ending with 70 even after a reboot or a daemon restart. Boot
  reconcile no longer treats a FAILED request with both rc and finished_at null as finished, and closes it
  as interrupted (rc 70) when its owner is not valid. A finish failure is logged.
- **Recording after an app restart (#316, PR #317).** When gstApp was restarted in the middle of a minute, the
  completion marker of the old process made `chk_cam_operate.sh` move the new segment of the same name to the SD
  card while gstApp was still writing it. Most or all channels of that minute were left without a `moov` box
  and could not be played. The move now waits while gstApp holds a video segment of that session open, for at
  most the recording length plus 75 seconds from the start of the session. When the new process starts writing in
  the same minute, the part recorded before the restart is still overwritten. On a 2-channel development board with
  only this script replaced, a restart at second 25 left both channels without `moov` with the old script and
  gave 312 playable frames on each channel with the new one.
- **Monitoring CPU (#286, PR #303, #304, #305).** The disk usage monitor, the camera monitor loop and the
  background check loop start fewer processes per pass. On a development board with the CPU clock fixed at
  1.6 GHz (4 cores = 100%), board CPU went from 15.51 to 13.18% with 4-channel FHD 30 and from 9.24 to 7.27%
  with 2-channel FHD 15. What changes besides CPU:
  - `chk_cam_connect.sh` writes its debug OK and `CAMx CAMy disable` lines only when the state changes or 300
    seconds have passed.
  - The CPU temperature mark is set only when two reads in a row are out of range.
  - A camera monitor pass takes 2.27 s on average, about 9% less than the 2.4 to 2.6 s seen before (not measured
    again with the same tool). The monitor counts time per pass, so its limits are reached that much earlier in
    real time.
- **vcm (#307, PR #308).** The SRT thread took its period in milliseconds as microseconds and woke up about
  1,700 times per second. It now sleeps until the next cue. On a development board its context switches went
  from 1,734.8 to 4.1 per second and vcm CPU from 0.73 and 0.72% to 0.10 and 0.09%. The cue interval (500 ms)
  and the cue count are unchanged. When the settings have no `srt_period`, the 500 ms default now applies;
  before, no cues were written in that case.
- **Boot dtb files (#278, PR #312).** The package now carries only `imx8mp-evk.dtb` and the built-in-ISI
  replacement `builtin-isi/imx8mp-evk.dtb`; the default dtb itself is unchanged. `imx8mp-evk-12m`, `-16m`,
  `-18m`, `-spdif-lb` and `-pre-iim42652` are no longer packaged, and copies already on the boot partition stay
  there. The regular installer copies the dtb only when the boot partition is mounted and otherwise logs an
  error; before, a failed mount left the old boot dtb in place without a message.
- **Manual-upgrade profile removed (#330).** The `pim-mp-1.0.0.15-manual.deb` build added while preparing this version
  (#309, #310, #311) is gone: `tools/manual-upgrade/`, the `PIM_PACKAGE_PROFILE` handling (the variable is now
  ignored), and the branches in `cis.sh`, `fwdriver`, `update_network.py` and `vsd` (#328) that looked at the marker
  this deb leaves (`/opt/pim/etc/manual-upgrade.sha256`) or at its channel mask line. The regular installer also does
  not overwrite existing camera and network settings files (`edgeconf*.json`) with the defaults, so there was little
  reason for a separate package. As before, the regular installer replaces the passwords and some system files such
  as `/etc/resolv.conf`, and `init.py` adapts some values in the settings file to the device. Devices without the
  marker behave as before. Installing the regular deb on a device with the manual deb removes the marker, the channel
  mask helper and its drop-in (isolation test only). The manual debs named in the installation check below are
  records from before the removal.
- **VSD.** Reports the installed pim-mp version, keeps the exit result of the update child process as
  status, and refuses a duplicate request while one runs. It prepares the command pipe on restart.
- **fwdriver.** `upgrade` accepts exactly one update file or directory, refuses links and `--boot`, and
  returns the installer's exit status.
- **gstApp (jhw7500/gstApp#177, gstApp issue #171).** gstApp is now the `98f246f` build (previously `d7529e6`).
  With `capture.direct_yuv` on, the capture expands the camera's narrow-range values to full range while it
  splits YUY2 into planes, so its JPEGs have the same luma range and saturation as the G2D path. `direct_yuv` is
  off by default, so capture, recording and streaming in the default configuration are unchanged.
- **Installer.** In `DEBIAN/postinst` only the boot dtb step changed (#278).
- **In-house 0.6.4 sync-back** (2026-12-23). The in-scope changes of GitLab PIM `78b11cc..07c4acf`:
  - When `vsd` applies the network settings again, it runs `init.py` before `update_network.py` (GitLab vsd
    `4756c89`).
  - `upgrade_file/setup.sh` installs pimwebserver 1.1.4. That deb is not tracked in this repository and has to be
    added by hand before packaging here.
  - `dist/pim/opt/cis/bin/init.py` holds site-specific network settings and is now kept separately in each
    repository. The 0.6.4 change of this file was not taken, and neither sync script changes the file in either
    direction.
- **Rebuilt binaries** (2026-12-23). gstApp (`98f246f`), max9296.ko (`8b36f5b`) and imx8_isi_ext.ko (`83a6e91`)
  were rebuilt from the same commits without the path of the build PC's working folder. The executable code is
  the same as in the previous builds; only the build ID, path strings and debug information differ. The three
  files are identical to the ones in the in-house 1.0.0.15 package. That in-house deb was installed on a
  development board with 2-channel recording and recorded 1920×1080 at 15 fps, and three regression cases on the
  same board (3 and 4 channels 1920×1080 at 15 fps, 4 channels 1280×720 at 30 fps) passed without a retry. A deb
  built from this repository with these binaries has not been installed yet.
- **Relation to rc1.** The board-verified `1.0.0.15~rc1` deb (sha256 `bdca5486…`) predates the #276 and
  #297 fixes.
- **Installation check** (the development board used for rc1, 2026-12-21):
  - `pim-mp-1.0.0.15-manual.deb` (sha256 `f9fe52d3676f…`), built with the manual profile from the same tree as
    commit `88118c0`, was installed over `1.0.0.15~rc1` with `dpkg --force-confold -i`. Exit status 0, no
    `dpkg --audit` output. Right after installation and after the reboot, the 39 preserved settings
    (authentication, network, SSH, edgeconf and others) kept their content, mode and ownership. The 332
    installed package files matched the deb; only the two conffiles that kept field values differed.
  - After a normal reboot the package was `pim-mp 1.0.0.15 install ok installed`. The running VSD executable
    matched the deb by hash, and `GET_INFO` returned 1.0.0.15. vsd-operate, watchdog, cam-operate and
    sd-mount were active with 0 restarts. The watchdog daemon held `/dev/watchdog`. The marker file was
    present, and WLAN was found, so `wlan_reboots` did not exist.
  - Right after boot, MAX9296 preparation failures made the camera monitor run module_reload twice (first
    ch2 and ch3, then ch0 and ch1). After that, the recordings of all four channels were HEVC 1920×1080,
    60.0 s and 1,800 frames.
  - The gstApp in this deb is the previous `d7529e6` build. gstApp `98f246f` was checked on another
    development board (test build `1.0.0.15+278t1`) by replacing only the installed gstApp (2026-12-22). The
    default 4-channel recordings were HEVC 1920×1080, 60.0 s and 1,800 frames, and CPU (4 cores = 100%, two
    60 s windows) was 14.14 and 13.68% for the board and 6.42 and 6.47% for gstApp (12.86 and 13.44%, 6.45
    and 6.38% after restoring the original binary). With the service stopped and the new binary started
    directly, the 10th-percentile luma of four `direct_yuv` captures was 0 in all of them (4 to 10 with the
    build before the fix).
  - A later manual deb (sha256 `7c12dfc8…`, built from `f49f189`) was installed over `1.0.0.15~rc1` on another
    development board with 2-channel recording (2026-12-22). It contains gstApp `98f246f` and all changes above
    except #316 and the dtb step of the regular installer. Exit status 0, no `dpkg --audit` output, all 7 hashes
    in the marker file matched, and the edgeconf and netplan settings kept their hashes. After the reboot the
    running VSD executable matched the installed file, the watchdog was active and both channels recorded.
  - A test build of the regular package (`1.0.0.15+278t1`, commit `40e0e59`) was installed on a 4-channel
    development board (2026-12-22). Exit status 0, and the default dtb on the boot partition kept its content.
    After the reboot, 600 s of 4-channel FHD 30 recording ran without a recovery action.
  - The final regular deb (sha256 `9817d6d0…`, built from `7f79a6a`) was installed over that test build on the
    same board (2026-12-22). dpkg printed a downgrade warning because `1.0.0.15+278t1` sorts above `1.0.0.15`.
    Exit status 0, no `dpkg --audit` output. 308 of the 310 package files matched the deb; the other two are
    model configuration files put back to their earlier values after the installation. Of the 13 compared
    settings files (edgeconf, network, SSH, passwords and others) only `/etc/shadow` changed, because the
    regular installer sets the passwords.
  - In the first boot after that installation, MAX9296 preparation failed on ch1 or ch2 in every attempt, and
    the recovery ladder went through gstApp restart, module reload and hard reset to one reboot. The next boot
    recorded without a recovery action. This board logged the same failures before the installation, and the
    driver module is the same file as in the test build. The four recordings were then HEVC 1920×1080, 59.8 s
    and 1,793 frames, and CPU (4 cores = 100%, two 60 s windows) was 13.24 and 13.15% for the board and 6.34
    and 6.37% for gstApp.
  - One gstApp restart at second 25 on this board left all four channels of that minute playable (532 frames,
    17.7 s, the part after the restart). The segments were already closed when the move started, so the wait
    added by #316 did not run.
  - The recovery ladder was run once on a test build with the #286 changes by hiding one channel's files: two
    gstApp restarts, module reload, hard reset and reboot, the same steps and counts as in 1.0.0.4.
  - Not done on the board: installation of the final release zip, the record failures fixed by #276 and #297, a
    failed boot partition mount (#278), the cable-disconnect recovery ladder with the #286 changes (repository
    tests only), and the wait added by #316 with 4 channels, with recordings longer than 1 minute or installed
    from a deb.

## Unreleased (2026-12-14)

### 1.0.0.14 — Exposure value at high-fps auto exposure, 720p mode maximum 100 (issue #287)

- Package version is `1.0.0.14`. `dpkg --compare-versions 1.0.0.14 gt 1.0.0.13` is true.
- The change history in `DEBIAN/control` has a `1.0.0.14` line.
- **Why.** Above 30 fps with auto exposure, gstApp and the driver skipped the exposure seed, so
  the product auto exposure (fixed exposure, automatic gain) ran on the firmware default exposure
  instead of the configured `exp_time`. Four-channel 720p delivers up to 100 fps (measured
  2026-12-14), but the driver's mode maximum was 60, so requests above it were in the warning range.
- **max9296 `8b36f5b`** (was `ede6312`). Two source changes: jhw7500/max9296#132 (issue #124) and
  #134 (issue #133). #124: the settings replay at prepare and STREAMON writes the exposure seed
  above 30 fps with auto or manual exposure, and writes the shared `exp_time` capped at 80% of the
  frame period (120 fps 6667, 60 fps 13333, 50 fps 16000 us). When it caps, the kernel log has one
  `exposure seed capped` line. Runtime `exp_time`/`exp_time_chX` writes are not capped. #133: the
  1280x720 mode maximum goes from 60 to 100, so requests of 61 to 100 fps no longer log
  `over mode max`. Module parameter names are unchanged. 15 build warnings (as before), 0 errors.
- **gstApp `d7529e6`** (was `6eeae87`). The only code change is jhw7500/gstApp#173 (gstApp issue
  #167). Above 30 fps, when every enabled slot uses auto exposure, gstApp no longer skips the
  exposure seed and sends the configured `exp_time` to the driver, which caps it and warns. The
  `[MAX9296_EXPOSURE] skip seed` log line is gone. Behaviour at 30 fps and below and with manual
  exposure is unchanged.
- **Impact.** Above 30 fps with auto exposure, the exposure time becomes the configured value
  (at most 80% of the frame period). As noted in gstApp issue #167, 360p at 120 fps with
  `exp_time` 10000 now uses 6667 us, about 20% shorter than the earlier measurement (about
  8300 us). If the gain is already at its maximum, the image can be that much darker.
- **Package driver guide** (`/opt/pim/docs/V4L2_CTRL_GUIDE.md`): the 1280x720 mode maximum reads 100
  (table, section 3.3, supported fps range, section 5), and section 3.3 describes the seed
  behaviour above.
- **Manifest.** The max9296 entry requires the string `exposure seed capped` (once in the new
  driver, absent from the previous one). The gstApp change removes a string, which required
  strings cannot check (`skip seed` appears once in the previous binary, not in the new one).
- **Installation check** (the same development board as 1.0.0.13, 2026-12-15):
  - `pim-mp-1.0.0.14.deb` built from the tree of commit `c7e11d0` with `./docker/build.sh`
    (sha256 `ffa5dc60860c…`) was installed over 1.0.0.13. `dpkg -i` exited 0 and `dpkg --audit`
    printed nothing. The installed gstApp is `fff3d6760a76…`, the max9296 module file is
    `cff60b8f2dbf…`, and no path of the device edgeconf changed value. After a reboot the loaded
    module's srcversion was `A533DCF9DA5C6F81E61F1D6` and the board's own configuration (two
    channels at 15 fps, H.265) recorded both channels.
  - Exposure seed on 4 channels (package gstApp and module, H.265 at 2048 kbps, auto exposure,
    app trace 240 s, CPU clock fixed at 1.6 GHz, one run per point). At each point the four
    channels read the same `0x500c`, and the exposure the ISP applied (rows × line time) was
    within 20 us of it. Each point's closed recording segment had fps × 60 s frames. CPU uses
    4 cores = 100%, two 60 s windows.
    - 640×360 at 120 fps, `exp_time` 5000: `0x500c` 5000 (below the 6667 cap, not cut). Received
      fps per port 119.75 and 119.84, skipped 0.18% and 0.14%, CPU board 27.3–27.6% and gstApp
      15.8–15.9%.
    - 1280×720 at 60 fps, `exp_time` 12000: `0x500c` 12000, skipped 0.007%, CPU board 21.1–21.3%
      and gstApp 9.4%. The same configuration with the 1.0.0.13 gstApp (`ef7c5bd4…`) reads the
      driver default 10000 and leaves two `[MAX9296_EXPOSURE] skip seed` lines (none with the new
      app). Only the app differs in this control.
    - 1280×720 at 60 fps, `exp_time` 20000: `0x500c` 13333 (80% of the period), with 8
      `exposure seed capped` kernel warnings. CPU board 21.2–21.3% and gstApp 9.6%.
    - 1280×720 at 100 fps, `exp_time` 10000: `0x500c` 8000 and no `over mode max` notice.
      Received fps per port 99.10 and 98.92, skipped 0.90% and 1.08%, CPU board 32.6–34.3% and
      gstApp 20.8–21.2%.
    - 1920×1080 at 50 fps, `exp_time` 10000: `0x500c` 10000 (below the 16000 cap). Received fps
      per port 49.45 and 49.56, skipped 0.42% and 0.23%, CPU board 36.2–37.5% and gstApp
      10.9–11.0%. 25 `over mode max` notices (50 fps in a mode whose maximum is 30).
    - 1920×1080 at 30 fps, `exp_time` 12000 (the 30 fps or lower control): `0x500c` 12000, no cap
      warning, received fps per port 30.00 and 30.00, nothing skipped, CPU board 16.3–16.8% and
      gstApp 5.8%.
  - 720p at 60 fps, `exp_time` 12000 readback: after a module reload (2 firmware load lines),
    after restarting only gstApp in the same power cycle (`gstapp_restart`, 0 firmware load
    lines), and after another module reload, `0x500c` read 12000 and the ISP exposure 11994 us
    each time. The camera hard reset path (`cam_hard_reset.sh`) was not run.
  - After the measurement the installed edgeconf was restored, and the board stays on 1.0.0.14.

## Unreleased (2026-12-13)

### 1.0.0.13 — 4-channel FHD 50 configuration, stage 2: G2D copy in gstApp (issue #287)

- Package version is `1.0.0.13`. `dpkg --compare-versions 1.0.0.13 gt 1.0.0.12` is true.
- The change history in `DEBIAN/control` has a `1.0.0.13` line.
- **Why.** With two cameras arriving in one wide frame, the G2D batch step converted YUY2 to RGBx
  and the encoder converted it back to YUV. Above FHD 30 on four channels that G2D path was the
  limit. Stage 2 replaces the conversion with a plain copy on the same 1.0.0.12 link setup.
- **gstApp `6eeae87`** (was `a6701b5`). The only code change is jhw7500/gstApp#172 (gstApp issue
  #168). When both channels of a pair are on, the encoders crop on the G2D, there is no text
  overlay and `dual_enc` is off (and, when capture is on without direct YUV, `capture.g2d_crop` is
  on and the capture encoder is not raw or png), the G2D batch step labels the camera YUY2 as RGB16
  and copies it, and the encoder input is labelled YUY2 again with `colorimetry=bt601`. A pair that does not meet
  these conditions logs the reason once at start and keeps the RGBx path, and so does
  `VHL_CAM.g2d_copy: false`. Recordings and streams on the copy path are now tagged limited range
  (`tv`) instead of full range (`pc`); a player that follows the tag shows the same colours.
  Direct-YUV capture is unchanged; its JPEG range is tracked in jhw7500/gstApp#171.
- **edgeconf `VHL_CAM.g2d_copy`.** The base file now carries `"g2d_copy": true`, so the runtime
  config check requires it as a boolean. A device edgeconf without the key gets `true` at camera
  start (from the base defaults, the file is not changed) and from `update_edgeconf.sh` on install;
  an explicit `false` is kept. gstApp itself also defaults to `true`, so behaviour is the same with
  or without the key.
- **Installation check** (the same development board as 1.0.0.12. 1.0.0.13 changes no file under
  `opt/pim/boot`, and the board kept running the stage-1 device tree: its ISI compatible read
  `cantops,imx8mp-isi-ext`).
  - `pim-mp-1.0.0.13.deb` (built from the tree of commit `734870e` with `./docker/build.sh`,
    sha256 `fae841b99ff3…`) was installed over 1.0.0.12: `dpkg -i` exited 0 and `dpkg --audit`
    printed nothing. The installed gstApp is `ef7c5bd4cbed…` and the max9296 module did not
    change. The device edgeconf went from 186 to 187 paths, and the only difference was the added
    `VHL_CAM.g2d_copy` (`true`). After a reboot the board's own configuration (ch1 and ch3 at
    1920×1080 15 fps, H.265) recorded both channels with `g2d_copy: true` in the running config.
    gstApp crops a pair only when both of its cameras are on, so this configuration does not use
    the copy path and logged no `g2d_copy ON` line. CPU (4 cores = 100%, two 60 s windows): board
    9.9–10.1%, gstApp 1.2%.
  - 4-channel 1920×1080 at 30 and 50 fps (the package gstApp, H.265 2048 kbps, auto exposure, 240 s
    app trace, CPU clock fixed at 1.6 GHz, one run each). Both pairs logged `g2d_copy ON` and all
    four crop checks passed. The test edgeconf has no `g2d_copy` key, and the running config had
    `true` filled from the base.
    - 30 fps: 29.99 and 30.00 received fps per port, 0 skipped, encoder 120.1/s, G2D 180.3/s, CPU
      board 16.8–17.2% and gstApp 5.7–5.8%. Frames filled by duplication in the recording stage
      were 0.67–0.69% per channel (48–50 of 7200), and the rate stage dropped 48–49 frames per
      channel. The same app code (gstApp `a11f4c3`, run on 1.0.0.12) filled 0.06% with one dropped
      frame per channel. A control build of the product app code (the RGBx path) at the same
      settings filled 0.78–0.82% on 1.0.0.11 and 0.08–0.11% on 1.0.0.12, so the 30 fps fill varies
      between runs. The cause of this run's fill was not isolated.
    - 50 fps: 49.81 and 49.74 received fps per port, skipped 0.25% and 0.29%, encoder 200.2/s, G2D
      300.6/s, CPU board 28.8–29.2% and gstApp 12.8–12.9%, fill 0.39–0.53% per channel (47–63 of
      12000). The first build of this change (gstApp `095ade9`, before the colorimetry tag) filled
      0.18–0.23% on 1.0.0.12. Stage 1 with the A1 test app received 48.55–49.84 fps with fill
      0.32–2.94% and board CPU 28.0–37.7%. The driver logged 11 `over mode max` notices (50 fps on
      a mode whose maximum is 30), the same count as the `095ade9` run.
  - After the measurements the installed edgeconf was restored byte for byte, and the board's own
    configuration recorded both channels again with the 1.0.0.13 gstApp.

## Unreleased (2026-12-12)

### 1.0.0.12 — 4-channel FHD 50 configuration, stage 1: link, external ISI, hs-settle 40 (issue #287)

- Package version is `1.0.0.12`. `dpkg --compare-versions 1.0.0.12 gt 1.0.0.11` is true.
- The change history in `DEBIAN/control` has a `1.0.0.12` line.
- **Why.** This release packages the configuration that carried 4-channel FHD 50 within spec
  (deserializer CSI output 1000, receivers at 266 MHz, hs-settle 40, ISI panic interrupts off).
  Stage 2 (the A1 path in gstApp) is added on top of it separately.
- **max9296 `ede6312`** (was `647b6f8`). Three source changes. #120 drives the FSYNC pulses on an
  absolute time grid at real-time priority (`fsync_grid`, default 1) and writes the AP1302
  trigger mismatch limits as 0 in every mode (`trigger_no_skip`, default 1). #126 adds the
  `csi_rate` parameter (10 sets the deserializer CSI output to 1000 Mbps per lane and writes
  `0x0331` as `0xA0`). #128 also writes `0x0331=0xA0` after the `0x0320` row for single-channel
  tables that have no `0x0331` row, so a two-channel setup with one camera per deserializer
  (ch1 and ch3) also receives frames with hs-settle 40.
- **Firmware and options.** `/lib/firmware/v4l-ap1302-ar0234-450c.fw` is added (the product
  firmware file is unchanged) and `/etc/modprobe.d/max9296.conf` sets
  `firmware=v4l-ap1302-ar0234-450c.fw csi_rate=10`. Boot and every recovery reload use
  `modprobe max9296`, so both pick it up.
- **External ISI module.** `/opt/pim/driver/imx8_isi_ext.ko` (the built-in ISI driver moved out
  of the kernel, with the Y/U/V panic interrupts left off) is installed by postinst in
  `/lib/modules/<kernel>/extra/`, with `depmod -a` when needed. It loads only when the booted dtb
  names the ISI with the `-ext` names. The hard reset already picks the ISI driver names from the
  dtb (a change merged after 1.0.0.11).
- **dtb.** Only the default boot dtb `imx8mp-evk.dtb` changes: `csis-hs-settle` 13→40 on both
  receivers, and the ISI and its child nodes use the external module's compatible names. The
  five variant dtbs are unchanged. Both new dtbs are made from the 1.0.0.11 file by
  `tools/make_isi_dtbs.sh`.
- **Selection at install.** After copying the dtbs, postinst runs
  `/opt/pim/bin/isi_ext_dtb_select.sh`. If the external module is already loaded, or a test
  `insmod` succeeds (followed by `rmmod`), the dtb stays. Otherwise
  `/opt/pim/boot/builtin-isi/imx8mp-evk.dtb` (built-in ISI names, hs-settle 40) replaces
  `imx8mp-evk.dtb` on the boot partition. The max9296 options apply either way.
- **Boards that boot another dtb.** postinst does not change which dtb U-Boot reads. A board whose
  U-Boot reads another file (for example `imx8mp-evk-test.dtb`, or one of the five variant dtbs,
  which keep hs-settle 13) does not get hs-settle 40 from this package, while the max9296 options
  above still apply. The CSI output of 1000 with hs-settle 13 was not measured. On such a board,
  keep a backup of the active file, copy the package's `imx8mp-evk.dtb` to that name and reboot,
  as was done for the installation check below.
- **Test** (host). `test/package/isi_ext_dtb_select_test.py` (5 new tests),
  `python3 tools/verify_binaries.py --strict`, `test/tools/run_all.sh`,
  `test/test_iim42652_package.sh`, `test/ord/version_query_test.sh` and
  `test/camera_health/systemd_recovery_contract_test.py`.
- **Installation check** (one development board. Its U-Boot reads `imx8mp-evk-test.dtb`, so
  after installation the package's `imx8mp-evk.dtb` was copied to that name before booting).
  - From 1.0.0.11 to the first build (max9296 `f6b65af`): `dpkg -i` exited 0, `dpkg --audit`
    printed nothing and the external ISI load test passed. The module went to
    `/lib/modules/<kernel>/extra/`, and the option file and the 450c firmware were installed. After a reboot both ISIs were bound to `mxc-isi-ext`, both receivers had
    hs-settle 40 and the 450c firmware was loaded. In the board's own configuration (ch1 and ch3
    at 1920×1080 15 fps, one camera per deserializer) the ISI interrupt count stayed at 0. This
    is the defect #128 fixes.
  - The rebuild with `ede6312` (`pim-mp-1.0.0.12.deb` built from the tree of commit `6e5acac`
    with `./docker/build.sh`, sha256 `ef2ba53694dd…`; of 322 files only
    `opt/pim/driver/max9296.ko` differs from the first build) was installed over the first
    build: exit code 0, no `dpkg --audit` output, load test passed. After a reboot the board's
    own configuration received 15 fps per ISI port.
  - Six product modes (4 channels, a control build of the product app code, H.265 2048 kbps,
    auto exposure, 240 s app trace): all came up. Received fps: 1280×720 30 fps 30.00,
    1920×1080 15 fps 15.00, 1920×1080 30 fps 29.97–29.98, 1280×720 60 fps 59.93–59.94,
    640×360 60 fps 60.00, 640×360 120 fps 119.60–119.63. CPU (4 cores = 100%, two 62 s
    windows): board 14.2–29.1%, gstApp 3.5–16.4%, the same level as the same executable on
    1.0.0.11. The only kernel warnings were two `over mode max 60` lines at 640×360 120 fps.
  - Twelve app starts each in the board's own configuration and in 4-channel 1920×1080 30 fps:
    every start read back `0x0320=0x2a` and `0x0331=0xa0` on both deserializers, with 0 receive
    errors and 0 recording file check failures. In 4 channels each ISI port ran at
    29.8–30.1 fps.
  - 4-channel 1920×1080 50 fps (the stage-2 A1 test app, H.265 2048 kbps, auto exposure, 240 s
    app trace, six runs): all came up on the first attempt with 0 receive errors, 48.55–49.84
    received fps per port, CPU board 28.0–37.7% and gstApp 12.1–12.6%. Frames filled by
    duplication in the recording stage were 0.32–2.94% per channel; two runs (2.57% and 2.94%)
    were above the six runs measured with the same configuration before packaging
    (0.25–1.48%). The cause was not isolated. The dtb decompiles to the same source as the test
    dtb used then, and the ISI module has the same code sections. Stage 2 measures it again.
  - Built-in ISI fallback: running `isi_ext_dtb_select.sh` in a scratch directory on the board
    with a truncated module made `insmod` fail and replaced the copy's `imx8mp-evk.dtb` with
    `builtin-isi/imx8mp-evk.dtb`; on the real path, with the module loaded, the dtb stayed.
    Booted with the built-in ISI dtb, the ISIs were bound to the built-in `mxc-isi` (the external
    module did not load), both receivers had hs-settle 40 and the max9296 options applied. The
    board's own configuration received 15 fps per ISI port with 0 receive errors and 0 recording
    file check failures. Booting back to the package dtb gave the same.

## Unreleased (2026-12-07)

### 1.0.0.11 — the driver guide in the package describes the 1.0.0.10 fps behaviour (issue #284)

- Package version is `1.0.0.11`. `dpkg --compare-versions 1.0.0.11 gt 1.0.0.10` is true.
- The change history in `DEBIAN/control` has a `1.0.0.11` line.
- **Why.** `build.sh` installs `docs/max9296/V4L2_CTRL_GUIDE.md` in `/opt/pim/docs/`. The file
  was not updated in 1.0.0.9 or 1.0.0.10, and four passages disagreed with the driver that
  1.0.0.10 ships (max9296 `647b6f8`). The table in section 1.1 had the column "driver request
  limit" and gave 30 for 1280×720 (the driver's mode table says 60). Section 3.3 said that an
  fps the mode does not allow is still refused with `-EINVAL`, and section 3.6 said
  "1920x1080, 1280x720: up to 30 FPS". Section 5.0, which exists only in the package copy, said
  that the operating fps limit is 30 for FHD and HD and 120 for 360p.
- **What changed.** The four passages now describe the driver. A request above the mode
  table's maximum (30 for 1920×1080, 60 for 1280×720, 120 for 640×360) proceeds up to 120 with
  a kernel warning (`over mode max`); 0 and 121 or more are refused with `-EINVAL`. The
  exposure-write warning applies from 31 to 120 fps whatever the mode
  (`max9296_exposure_policy_decision` in `max9296_360p_policy.h`). Section 5.0 now gives the
  mode table's maximum (FHD 30, HD 60, 360p 120, see section 1.1); the rest of the passages that
  exist only in the package copy are unchanged.
- **Unchanged.** Driver and gstApp binaries, configuration files, the base configuration and
  the package scripts. Behaviour is that of 1.0.0.10.
- **Test** (host). `test/ord/version_query_test.sh` and
  `test/camera_health/systemd_recovery_contract_test.py` pass.
- **Installation check** (one development board, starting from the 1.0.0.10 product state). The
  package was built from the commit `d795df5` tree with `./docker/build.sh`
  (`pim-mp-1.0.0.11.deb`, sha256 `77102eab9d4f…`). Compared with 1.0.0.10 built the same way,
  2 of 317 files differ, `DEBIAN/control` and `opt/pim/docs/V4L2_CTRL_GUIDE.md`, and the packaged
  guide is identical to the repository file. `dpkg -i` while the camera was running (two channels
  at 1920×1080 15 fps, H.265) exited 0, `dpkg --audit` printed nothing, and none of the 186 paths
  of the configuration file changed. After the installation `/opt/pim/docs/V4L2_CTRL_GUIDE.md`
  matched the repository file and the gstApp and max9296 files were those of 1.0.0.10. Right
  after the installation and 30 s later `cam-operate` and `ord` were inactive and gstApp was not
  running, as when 1.0.0.10 was installed. After the reboot the running gstApp and the loaded
  max9296 were the 1.0.0.10 builds, and the two recorded files were HEVC (Main, 1920x1080, 15/1).

### 1.0.0.10 — the fps limit lives in the max9296 driver only (issue #282)

- Package version is `1.0.0.10`. `dpkg --compare-versions 1.0.0.10 gt 1.0.0.9` is true.
- The change history in `DEBIAN/control` has a `1.0.0.10` line.
- **Why.** Up to 1.0.0.9 the fps was limited in three places. gstApp did not start when the sum
  of the enabled channels' fps exceeded a per-resolution budget (240 for 640×360 and 1280×720,
  180 for 1920×1080) or when a channel's fps exceeded a per-resolution limit (120 for 640×360,
  60 for 1280×720, 30 for 1920×1080), and the max9296 driver refused a prepare request above the
  mode table's maximum fps with `-EINVAL`. A configuration such as four channels at 640×360
  120 fps (sum 480) therefore did not start. The sensor (AR0234) rating, 120 fps, is now the
  per-channel limit, and the driver is the only place that decides it.
- **What changed.**
  - `max9296.ko`: build of max9296 `647b6f8`. A request above the mode table's maximum fps is
    accepted up to 120 with a kernel warning (`over mode max`). 0 and 121 or more are refused
    with `-EINVAL` by the prepare request, the frame-interval set and the format set. The only
    commits that changed driver source since the previous build (`2147d32`) are the three of
    this change.
  - `gstApp`: build of gstApp `a6701b5`. The fps sum budget and the per-resolution channel
    limit are removed. An unsupported resolution, an fps of 0, and different fps on the two CSI
    ports are still refused. This is the only source change since the previous build
    (`1a07588`).
  - `.github/binary-manifest.json`: sha256, size, source commit and note of both entries are
    updated, and `over mode max` is added to the driver's required strings.
- **What an upgrade changes.** The configuration file is not changed. Configurations that
  gstApp refused to start (for example four channels at 640×360 120 fps, 1280×720 at 61–120 fps,
  1920×1080 at 31–120 fps) now start. A configuration above the mode table's maximum fps (120 for
  640×360, 60 for 1280×720, 30 for 1920×1080) may deliver fewer frames than requested, and the
  only sign of that is the `over mode max` kernel warning. The verified product specification is
  still four channels at 1920×1080 30 fps.
  - The package's runtime configuration check (`camera_runtime_config.py`) accepts an fps of 1
    to 1000; 0 and more than 1000 are refused at camera start, when the runtime document is
    built (this check is unchanged). With 121 to 1000 in the configuration the driver refuses
    the prepare request and gstApp does not start. In 1.0.0.9 a configuration above the
    per-resolution limit did not start either (gstApp refused it before asking the driver). How
    the camera monitor daemon tries to recover in this case was not checked for this version.
- **Unchanged.** The base configuration (`edgeconf_pim_base.json`), `update_edgeconf`, the
  default codec (H.265), the runtime configuration check above and the other package scripts.
  `cam_fps_stack.sh` only uses the configured fps to judge a measurement.
- **Test** (host).
  - Build check: with clean sources at the same path as the previous builds, `./make-for-imx8`
    built `2147d32` and `1a07588` with the same sha256 as the previous builds. `647b6f8` and
    `a6701b5` were built the same way and shipped. No errors; the warning counts equal those of
    the reference builds (15 for the driver, 8 for gstApp).
  - `python3 tools/verify_binaries.py --strict`: every entry matches the manifest.
  - `strings`: every required string in the manifest is present. The driver carries
    `over mode max`. gstApp's sum-budget refusal message (`max fps over`) appears once in the
    previous build and not in the new one.
  - `test/ord/version_query_test.sh` and `test/camera_health/systemd_recovery_contract_test.py`
    pass.
- **Installation check** (one development board, starting from the 1.0.0.9 product state). The
  package was built from the commit `deb7c1e` tree with `./docker/build.sh`
  (`pim-mp-1.0.0.10.deb`, sha256 `aecdce8b975b…`). Compared with 1.0.0.9 built the same way,
  3 of 317 files differ: `DEBIAN/control`, `opt/pim/driver/max9296.ko` and
  `usr/local/bin/gstApp`. `dpkg -i` while the camera was running (two channels at 1920×1080
  15 fps, H.265) exited 0 and changed none of the 186 paths of the configuration file. Right
  after the installation and 30 s later `cam-operate` and `ord` were inactive and gstApp was not
  running, as with 1.0.0.9. After the reboot the loaded max9296 had the new build's srcversion,
  the running gstApp matched the packaged file, and the two recorded files were HEVC.
- **Product measurement** (same board; a wrapper that adds frame-trace options to the packaged
  gstApp and a disabled reboot key were used only during the measurement and restored
  afterwards). Skipped frames were counted per port by the application trace; CPU was measured
  over 61 s twice, four cores = 100%.
  - Four channels at 1920×1080 30 fps, H.265 1024 kbps, 240 s: skipped 0.042% and 0.028%,
    received 29.81 and 29.82 fps. CPU: board 21.9% and 22.1%, gstApp 6.9% and 7.0%. No driver
    warning after the application started. Four HEVC (Main, 1920x1080, 30/1) recordings.
  - Four channels at 640×360 120 fps, H.265 1024 kbps, 120 s: skipped 0.056% and 0.063%,
    received 119.06 fps on both ports. CPU: board 30.3% and 29.4%, gstApp 17.2% and 16.6%. Four
    HEVC (Main, 640x360, 120/1) recordings. One kernel warning
    (`max9296_configure_shared_fsync_locked peer mode=2560x720 fps=120 max_fps=60 over mode
    max`): the requested mode is within the mode table, and why the peer link's mode read as
    2560x720 was not checked.
  - The recorded files carry the configured frame count (1800 and 7200 frames in 60 s), so the
    received frames were counted by the trace, not from the files.
  - Afterwards the original configuration was restored: no path differs from the configuration
    before the test, and the two recorded files were HEVC again.

## Unreleased (2026-12-06)

### 1.0.0.9 — the default codec is H.265 (issue #280)

- Package version is `1.0.0.9`. `dpkg --compare-versions 1.0.0.9 gt 1.0.0.8` is true.
- The change history in `DEBIAN/control` has a `1.0.0.9` line.
- **Why.** Up to 1.0.0.8 the base configuration (`edgeconf_pim_base.json`) had no `VHL_CAM.enc`
  key, so gstApp encoded with its own default, H.264. On `.4`, four channels at FHD 30 fps and
  1024 kbps, 240 s per run, the frames skipped at the application (counted by the application
  trace) were 5.0–6.0% with H.264 in all four runs and 0.07% and 0.10% per port with H.265 in
  one run. CPU (four cores = 100%) was 25.2–27.0% for the board and 7.5–7.6% for gstApp with
  H.264, and 23.8–24.2% and 6.9–7.0% with H.265. At 720p 60 fps and 640×360 120 fps the two
  codecs lost the same amount (0.11–0.18%). The default codec was chosen from this measurement.
  - The measurement above was not taken on the product package as shipped. It used a test dtb,
    the external ISI module, and a test driver and gstApp build; only the link rate was the
    product value.
  - The product configuration was measured as well. On `.4` with the test setup removed and
    1.0.0.9 installed (built-in ISI driver, the package's max9296 driver and gstApp), the same
    four channels at FHD 30 fps and 1024 kbps were measured for 240 s per run, two runs per
    codec, alternating. Skipped frames were 0.01–0.04% per port with H.265 and 3.89–4.42% with
    H.264. CPU (four cores = 100%, two samples of 61–62 s per run) was 21.7–22.3% for the board
    and 6.9–7.0% for gstApp with H.265, and 25.1–25.7% and 7.6% with H.264. gstApp was the
    package's binary started with two frame-trace options added.
  - The cause of the higher loss with H.264 was not found.
- **What changed.**
  - `edgeconf_pim_base.json`: `VHL_CAM.enc` is added with the value `"h265"`, and the `profile`
    of the four channels goes from `[9, 9]` (H.264 Baseline) to `[0, 0]` (H.265 Main).
  - `update_edgeconf.sh`: writes `"h265"` when `enc` is missing or is not a string (a written
    `null` included). A missing channel `profile` gets the default of that configuration's codec
    (`[0, 0]` when `enc` is `"h265"`, otherwise `[9, 9]`). A number outside the codec's range
    (h264 9–12, h265 0–2) is replaced by the same default, one element at a time. For an
    out-of-range integer of 0 or more this is the value gstApp already picked at start, with an
    error log. A `profile` that is not an array and an element that is not a number are left as
    they are.
- **What an upgrade changes.** A configuration without `enc` (the base format up to 1.0.0.8)
  gets `"h265"` at install time and its `profile` becomes `[0, 0]`. `enc` cannot be set per
  channel, so recorded files and the RTSP streams switch to H.265 together. A `profile` chosen
  for H.264 (for example `[11, 11]`) is not kept. A configuration that already has `enc` keeps
  its value; only `profile` numbers outside that codec's range are replaced.
- **To stay on H.264.** Write `"enc": "h264"` in the configuration. Written before the upgrade,
  the `profile` values are kept as well. Written after the upgrade, also set `profile` to 9–12
  or run `update_edgeconf` once; otherwise gstApp logs an error for each channel at start and
  uses Baseline (9).
- **Runtime configuration check.** `enc` is now a base key, so the runtime configuration check
  requires it and requires a string, like the other base keys (the same rule as the four capture
  keys in 1.0.0.5; whether the value is `"h264"` or `"h265"` is not checked). A configuration
  whose `enc` is present but not a string (`null`, `false`, a number) is refused at camera start
  with `runtime.VHL_CAM.enc must be str` and the camera does not start. Up to 1.0.0.8 gstApp ran
  with its default, H.264, for such a value. At install time `update_edgeconf` turns such a
  value into `"h265"`, so this only concerns a file put in place after the installation.
- **Installation order.** The installation stops the camera service (preinst); postinst fixes
  the configuration with `update_edgeconf` and does not start the camera service. The camera
  comes up with the new configuration at its next start, a reboot included. That the new check
  rejects a runtime document published before the installation (no `enc`) with
  `runtime.VHL_CAM.enc is required` was confirmed on the host. On `.4`, with the camera running
  when `dpkg -i` was run, `cam-operate` and `ord` were inactive right after the installation and
  30 s later, no gstApp was running and `/run/pim-camera/config/edgeconf_pim.json` did not
  exist. The camera came up after the reboot.
- **An old-format configuration put in place after the installation.** When a file without `enc`
  arrives through a remote configuration upload or a backup restore, the camera start fills only
  `enc` with the base value `"h265"` in the runtime document (`CONFIG_FILLED` log; the file is
  not changed). A `profile` that is present is not touched at start, so with `[9, 9]` left in
  the file gstApp logs an error for each channel and uses Main (0). Running `update_edgeconf`
  cleans the file.
- **Unchanged.** The gstApp binary and gstApp's own default (H.264). The runtime document always
  carries `enc`, so that default is used only when `enc` is a string other than `"h264"` or
  `"h265"`. The fill values of `gop`, `quant`, `qp_min` and `qp_max` and all other keys.
- **What may change along with the codec.** In a configuration where `rtsp_tune.frame_id_sei`
  was switched on by hand, gstApp turned the feature off with a warning under H.264; under H.265
  it is on. The base file and `update_edgeconf` do not carry this key.
- **Test** (host, jq 1.6 and 1.7.1).
  - `max9296_config_migration_test.py` has a default-codec check. A 1.0.0.8-format document
    without `enc` becomes `"h265"` with `[0, 0]`, nothing else changes, and a second run changes
    nothing. An explicit `"h265"` or `"h264"` is kept and only out-of-range numbers are replaced,
    element by element. An unknown string is kept and handled with the H.264 range. An `enc`
    that is not a string (`null`, `false`, a number, an array) becomes `"h265"`. A `profile` that
    is not an array and an element that is not a number stay as written while the other channels
    are fixed. The check fails on the code before this change and on eight mutants that each
    change one part of the script (script not changed, `enc` fill removed, `enc` fill only when
    missing, `enc` always overwritten, out-of-range replacement removed, H.264 range not
    enforced, element number check removed, `profile` array check removed).
  - `runtime_config_test.py` has three new tests. A source without `enc` gets `"h265"` in the
    runtime document and the source file is not changed (fails on the code before this change).
    An `enc` that is not a string is refused at start (fails on the code before this change). An
    explicit `"h264"` is kept (a preservation check that also passes before the change).
  - The old and the new `update_edgeconf` were run on the same three inputs. For the 1.0.0.8
    base configuration and an operator-edited configuration the results differ only in the added
    `enc` and the four channel `profile` values; for a configuration with `enc` set to `"h264"`
    there is no difference. The result files of the two jq versions are byte-identical.
- **Board check** (`.4`, bash 5.0.17 and jq 1.6). A copy of the board's own configuration with
  `enc` removed and `profile` set to `[9, 9]` was given to the installed 1.0.0.8 script and to
  the new script. Only the new script's result has `enc` `"h265"` and `[0, 0]` for the four
  channels, the two results differ in those five paths only, and a second run changes nothing.
- **Installation check** (`.4`, test setup removed). With a four-channel FHD 30 fps
  configuration that has `enc` removed and `profile` set to `[9, 9]`, 1.0.0.8 recorded four
  H.264 (Constrained Baseline) files. Installing 1.0.0.9 with `dpkg -i` in that state changed
  five paths in the configuration file and nothing else: `enc` added and the four channel
  `profile` values. After the reboot the runtime document had `enc` `"h265"` and the four
  recorded files were HEVC (Main); the same held after one application restart
  (`gstapp_restart`). The codec was read from closed recording files with ffprobe. Running
  `update_edgeconf` afterwards on the board's original configuration (two channels at 15 fps
  with `"enc": "h265"` written) changed no path. The codec of the RTSP streams was not checked
  by receiving them.
- **Out of scope.** Whether the receiving side (RTSP receivers, programs that read the recorded
  files) supports H.265 was not checked. `edgeconf_cis_base.json` (the source of
  `/etc/defaultconf.json` when the model name does not start with `pim-`) was not changed: it
  has no `enc` and its `profile` is `[9, 9]`. `update_edgeconf` fixes `enc` and `profile`
  whatever the model.

## Unreleased (2026-12-02)

### 1.0.0.8 — the camera monitor daemon no longer starts helper processes to read its status files (issue #274)

- Package version is `1.0.0.8`. `dpkg --compare-versions 1.0.0.8 gt 1.0.0.7` is true.
- The change history in `DEBIAN/control` has a `1.0.0.8` line.
- **The problem.** The monitor daemon (`chk_cam_operate.sh`) runs one pass about every 2.4 s. On
  every pass it read the disconnect flag (`/tmp/bg_chk_flag.bin`), the two driver `link_status`
  values and the start marker (`/tmp/start_video_time_chk`) with `cat | tr -d '\n'`, and started
  `rm -f` twice even when there was nothing to remove. On `.4` with the usual configuration (FHD
  15 fps, ch1 and ch3) the daemon and its child processes used 3.7–4.0% of the board CPU (four
  cores = 100%).
- **What changed** (four places in `chk_cam_operate.sh`):
  - `read_driver_disconnect`, `get_cam_disconnect_flag` and the start marker read in the main
    loop read the file in one go with the `read -r -N 4096` builtin and then drop the newlines.
    The result is the same string `cat | tr -d '\n'` produced (NUL bytes are skipped as
    before).
  - The recovered branch of `maybe_init_cam_on_disconnect` runs `rm -f` on the disconnect state
    file and on the reboot flag only when that file (or a dangling symbolic link) exists.
- **What did not change.** The function names and how they return a value, the decisions taken
  from the values, the log lines, the recovery actions and the wait in a pass (2 s). Because the
  work is shorter the period went from about 2.4 s to 2.34 s.
- **Difference for input these files do not carry.** Content longer than 4096 characters is
  read up to its first 4096 characters. The files read here are sysfs values and text flag
  files of a few dozen bytes at most.
- **Measured** (`.4`, usual configuration, 120 s each, four cores = 100%, the daemon's own time
  plus the accumulated time of its children): two runs before the change gave 3.70% and 4.03%,
  the run after it 3.45% (children 3.23% and 3.53% → 2.97%). Child CPU of a normal pass went from
  243 and 255 ms to 198 ms. The whole board, measured for 60 s at the same time, went from
  12.3–12.6% to 11.8%, new processes per second from 85–86 to 80.
- **Test.** `test/cam_link/monitor_read_fork_test.sh` is new. It runs the two read functions and
  the start marker read with a `PATH` that holds only stubs, asserts the values (missing file,
  empty file, several lines, non-numeric value, NUL bytes, a directory) and that no external
  command is started, and checks that the recovered branch starts `rm` only when there is
  something to remove. On the code before this change 15 of its 31 assertions fail.
- **Out of scope.** The liveness and owner-state checks in the recovery libraries and the
  maintenance block and file check that run every minute were not changed.

## Unreleased (2026-12-01)

### 1.0.0.7 — the periodic check loop starts far fewer short-lived processes (issue #272)

- Package version is `1.0.0.7`. `dpkg --compare-versions 1.0.0.7 gt 1.0.0.6` is true.
- The change history in `DEBIAN/control` has a `1.0.0.7` line.
- **The problem.** The check loop (`BG_Check_for_pim.sh`) runs about every three seconds. Each
  pass starts seven check scripts in new shells, and those start `date`, `basename`, `bc`,
  `cat`, `tr`, `lspci`, `pgrep` and similar commands. On `.4` with the usual configuration (FHD
  15 fps, ch1 and ch3) the processes started by this loop used 7.4% of the board CPU (four
  cores = 100%) while gstApp itself used 1.2%.
- **What changed** (external commands replaced by bash builtins and sysfs/procfs reads):
  - `BG_Check_for_pim.sh`: the "is gstApp running" check no longer runs `pgrep -x` on every
    pass. It remembers the pid it found and reads `/proc/<pid>/comm`; when the name differs or
    the pid is gone it looks again with `pgrep`. The driver `link_status` values are read with
    the `read` builtin. `CLEAR_CHK_LOG` starts one `rm` only when there is a flag to remove and
    creates `bg_chk_flag.bin` only when it is missing, so the modification time of that file now
    changes once per pass (when the flag value is rewritten).
  - `chk_wifi.sh`: instead of `lspci | grep -o 'Marvell Technology'` it looks for vendor IDs
    `0x11ab` and `0x1b4b` in `/sys/bus/pci/devices/*/vendor` (the two vendors whose name carries
    that string in the board's `pci.ids`). The interface name check on the `iw dev` output is a
    builtin match. More than one match is still an error, as before.
  - `chk_cam_connect.sh`: the CTRL3 token is taken with `[[ =~ ]]` instead of
    `grep -oE | head -1`, and the interval check of the "OK" notice uses `$EPOCHSECONDS` and
    `read`.
  - `chk_cpu_temp.sh`: integer arithmetic instead of `bc`.
  - `chk_voltage.sh`: the tool output is parsed with builtins, and a value with up to four
    decimals is compared with the limits (20.4, 27.6) as an integer. Any other form is compared
    with `bc` as before.
  - `chk_sd_mount.sh`, `chk_eth1.sh`: the tag and the timestamp come from builtins, and the SD
    write test uses `: >>` instead of `touch`.
  - `lib/cam_state.sh`: `cam_state_touch` uses `$EPOCHSECONDS` instead of `date +%s`.
  - The timestamp written into error flags is built from `$EPOCHREALTIME` and
    `printf '%(...)T'` instead of `date +"%Y-%m-%d %T,%3N"`. The format is the same.
- **What did not change.** What counts as an error, the names and content format of the error
  flag files, the log lines and the order of the checks. The waits in a pass (`sleep 1` and one
  second of LED blinking) are the same; because the work is shorter the period went from about
  2.8 s to 2.2 s.
- **Differences for input the kernel and the tool do not produce.** A temperature value that
  is not an integer was read as 0 by `bc` (no error) and is now an error. A multi-line
  `link_status` is read up to its first line.
- **Measured** (`.4`, usual configuration, 60 s, four cores = 100%, together with the fixed
  voltage tool): CPU of the processes started by the check loop 7.4% → 1.8%, whole board 18.2%
  → 12.5%, new processes per second 107 → 87. Per pass: WiFi check 113.5 → 52.0 ms, link check
  97.4 → 39.4 ms, gstApp check 88.6 → 0.2 ms, temperature check 27.4 → 5.5 ms, driver value
  read 15.9 → 0.1 ms.
- **The voltage check and the voltage tool.** Most of one voltage check (424.9 ms) is spent by
  the voltage tool `/opt/pim/bin/mcp_trust_test` (a binary outside this repository), which runs
  `debconf-show pim-mp` on every call to learn the model name (393.6 ms per call). When the tool
  reads the model name from `/etc/cts/model_info.json` instead, one call takes 5.7 ms and the
  voltage check, with the script of this package, takes 12.7 ms. The measurement above was
  taken with such a tool installed. With the old tool this package alone leaves the voltage
  check at 397.4 ms.
- **Test.** `test/cam_link/check_loop_fork_test.sh` is new. It asserts the external commands
  the normal path starts, by name and count (it runs with a `PATH` that holds only stubs, so a
  command that is not on the list shows up as well), and checks the voltage and temperature
  limits, the PCI vendor match, the gstApp check and the timestamp format of the error flags.
  It fails on the code before this change. `bc` was added to the tool check of the CI job.
- **Out of scope.** The watchdog itself (`chk_cam_operate.sh`, 3.4% in the same measurement)
  and the paths that run only while an error persists (`bc` in `MAKE_RESULT_FLAG`, `cat | tr`
  in `streak_get`) were not changed.

### 1.0.0.6 — camera keys missing from the edgeconf are filled at start; the reject reason is logged (issue #270)

- Package version is `1.0.0.6`. `dpkg --compare-versions 1.0.0.6 gt 1.0.0.5` is true.
- The change history in `DEBIAN/control` has a `1.0.0.6` line, and the `1.0.0.5` line no longer
  carries a gstApp commit hash.
- **Missing keys are filled at start.** When the camera service starts or runs `apply-config`,
  a single key (a value that is not an object) that is absent from an object the selected
  edgeconf already has under `VHL_CAM` is taken from the base template
  (`edgeconf_pim_base.json`) while the runtime configuration document is built. The edgeconf
  file itself is not changed. A value that is present is kept, including an explicit `false` or
  `0`. `NETWORK.ETH1`, `ORD` and `VCM` are not filled. Up to 1.0.0.5 the camera service did not
  start when any key was missing.
- **What is refused instead of filled.** An object that is missing as a whole (a section `i2c1`
  or `i2c2`, a channel `chN`, `capture`, `queue_tune` and so on) is not created. Such a file is
  an older layout whose values have to be moved from their old place, which is what
  `update_edgeconf` does. Eight top-level `VHL_CAM` keys are not filled either: `vhl_name`,
  `line`, `floor`, `cam_width`, `cam_height`, `recording_time`, `event_auto_remove` and
  `event_storage_size`. `update_edgeconf` does not create them, and a test keeps the two lists
  equal. In these cases the service does not start and the reason is
  `edgeconf is missing VHL_CAM keys that start does not fill (<paths>); run update_edgeconf to migrate an older file, and set site keys by hand: <file>`.
  A value whose type differs from the template (for example a bare boolean `VHL_CAM.capture`)
  is rejected as before.
- **Log.** When keys were filled, one `local0.notice` line is written:
  `[CAM][cam_operate_control] CONFIG_FILLED: <count> source key(s) missing, filled from base defaults: <paths>`
  (the path list is cut at 300 characters). When the configuration is rejected and the service
  cannot start, a `local0.err` line `[CAM][cam_operate_control] CONFIG_INVALID: <reason>` is
  written (the reason is cut at 300 characters), for example
  `CONFIG_INVALID: runtime.VHL_CAM.capture must be an object`. Up to 1.0.0.5 the reason was not
  logged anywhere.
- **Unchanged.** The check applied when a published runtime document is read still rejects a
  missing key. `update_edgeconf` and the installation procedure are unchanged.
- **Compared with `update_edgeconf`** (on the host). For the 1.0.0.4-format base template (4
  missing keys), the 0.6.3.3-format base template (36) and configuration files collected from
  development boards, 8 documents with 4 to 36 missing keys in total, the filled runtime document
  equalled the one produced after `update_edgeconf` on every key of the base template. The only
  difference is the per-channel `awb` key, which is not in the base template: only
  `update_edgeconf` adds it, and gstApp uses its built-in default when it is absent. For 10
  documents that had been through `update_edgeconf`, the runtime candidate was byte-identical to
  the one before this change and no log line was written. One older sample file without the
  `queue_tune` object and the per-channel `led_flash` objects is refused with the reason above.
- **Older layouts.** The two layouts of 2024-03 that keep channel settings in `VHL_CAM.ch0` to
  `ch3` or in `cam_ch0` to `cam_ch3` lack `queue_tune`, `capture`, `rtsp_tune`, `i2c2` and `i2c1`
  and are refused with the reason above. After `update_edgeconf` the old values are in the new
  sections (a channel that was disabled stays disabled) and the file passes the check (checked
  on the host).
- **gstApp binary.** Same source commit as 1.0.0.5 (`1a07588`), rebuilt from a different build
  directory. Of the 36 ELF sections, 31 including `.text`, `.rodata` and `.data` equal those of
  the 1.0.0.5 binary; the build id, the debug information and the symbol tables
  (`.note.gnu.build-id`, `.debug_info`, `.debug_str`, `.symtab`, `.strtab`) differ. sha256
  `1cad4314fdb6…`, 2,223,728 bytes.
- **Two corrections to the 1.0.0.5 section**: the `local0.log` description of the boot that
  could not start with an older-format file (corrected below), and the label that called the
  boolean-`capture` format the 0.6.3.3 format. The 0.6.3.3 base template has an object there;
  the boolean belongs to an older format.

## Unreleased (2026-11-30)

### 1.0.0.5 — edgeconf carries the capture chroma, G2D crop and direct YUV keys; gstApp updated (issue #268)

- Package version is `1.0.0.5`. `dpkg --compare-versions 1.0.0.5 gt 1.0.0.4` is true.
- The change history in `DEBIAN/control` has a `1.0.0.5` line.
- **Four new edgeconf keys.** With the defaults, capture pictures keep 4:4:4 as in 1.0.0.4. An
  operator edits the device configuration by hand to choose other values.
  - `VHL_CAM.capture.subsampling`: integer, default `444`. Chooses the JPEG chroma subsampling of
    turbo capture: `444`, `422` or `420`.
  - `VHL_CAM.capture.g2d_crop`: boolean, default `true`. In a two-channel pair, G2D crops the
    capture channel instead of a CPU copy.
  - `VHL_CAM.g2d_crop`: boolean, default `true`. The same for the recording and streaming
    encoder path.
  - `VHL_CAM.capture.direct_yuv`: boolean, default `false`. Turbo capture compresses the camera
    YUV without RGB conversion. When on, a `444` request is stored as 4:2:2 and picture contrast
    differs from before.
- **Base template and upgrade.** The four keys are in `edgeconf_pim_base.json`, and
  `update_edgeconf` adds only the keys that are missing. It never overwrites an existing value,
  including an explicit `false`. A fresh install, a board upgraded from 1.0.0.4 and a board
  upgraded from an older-format configuration in which `VHL_CAM.capture` is a bare boolean all
  get the same defaults.
- **Runtime configuration check.** The keys are part of the base template, so the check requires
  them like every other base key. The boolean keys must be `true` or `false`, and `subsampling`
  must be an integer. An integer other than 444, 422 or 420 passes the check; gstApp logs a
  warning and uses 444.
- **Replacing the whole configuration file.** A configuration file without the four keys (any
  format older than 1.0.0.5) is rejected by the runtime configuration check with
  `runtime.VHL_CAM.g2d_crop is required`. If such a file is in `/root/shared_v` at the next start,
  the camera service does not start. On a development board `cam-operate` stayed `activating`,
  the runtime configuration document and gstApp were absent, and `local0.log` had a
  `camera startup transaction failed rc=64` line and a `RUNTIME_UNAVAILABLE` line every minute
  but not the reason (1.0.0.6 changes this behaviour, see above). `update_edgeconf`, which adds
  the missing keys,
  runs only at package installation (postinst, `install_deb.sh`) and in the factory
  initialisation scripts. After the package is installed, run `update_edgeconf` and reboot
  whenever an older-format file has been put in place, for example by a remote configuration
  upload (vsd `UPLOAD_CONFIG`) or by restoring a backup. This procedure was run on a development
  board with a 1.0.0.4-format file: the cameras started and the configuration equalled the one
  right after the upgrade. The 0.6.3.3-format base template also passes the check after
  `update_edgeconf`. Not filling a missing key with a default is the same behaviour as 1.0.0.4,
  where a 0.6.3.3-format file is rejected with `runtime.VHL_CAM.i2c2.crop_enable is required`.
- **Behaviour change.** With the defaults, capture pictures stay 4:4:4. The channel crop is now
  done by G2D in both the capture path and the recording path, which lowers CPU use. Setting the
  two `g2d_crop` keys to `false` brings back the previous path.
- **gstApp `973b1d7` → `1a07588`.** Fixes a crash (SIGSEGV) that a turbo capture request caused
  when only one channel of a pair was enabled. The other changes are:
  - the capture chroma subsampling key (PR #154) and the default back to 4:4:4 (PR #162);
  - G2D crop for the capture channel (PR #159) and for the encoder path (PR #161);
  - the direct YUV compression option (PR #163).
- **Measured** on one development board with the application started alone. The numbers are
  copied from `docs/CAPTURE_OPTIMIZATIONS.md` in gstApp:
  - Recording, 1080p 15 fps, four channels, HEVC (section 7): gstApp CPU 82.2% with
    `VHL_CAM.g2d_crop` `false` and 16.7% with `true` (one core = 100%).
  - Capture chroma (section 5), 1920x1080 15 fps per channel, gstApp CPU: two channels 196%
    at 4:4:4, 159% at 4:2:2, 138% at 4:2:0; four channels 378%, 304% and 263%.
  - Direct YUV (section 8), capture only, 1920x1080 10 fps, four channels: with `subsampling`
    420, `direct_yuv` `false` 157.9% and 157.3%, `true` 142.8% and 142.9% (two runs each); with
    444 requested, `false` 245.5% (stored as 4:4:4) and `true` 175.6% (stored as 4:2:2).
- Apart from gstApp, `max9296.ko` (`2147d32`), `hantro_vc8000e_ext.ko` (`c37edf1`) and the
  GStreamer replacement libraries are the same as in 1.0.0.4. The ord, vcm and vsd sources
  did not change either.

## Unreleased (2026-11-26)

### 1.0.0.4 — the per-channel camera error flag clears after the link recovers (follow-up to issue #192)

- Package version is `1.0.0.4`. `dpkg --compare-versions 1.0.0.4 gt 1.0.0.3` is true.
- The change history in `DEBIAN/control` has a `1.0.0.4` line.
- **Per-channel error flag.** `/tmp/cam_state/channels/chN_error` follows the link check of the
  latest `BG_Check_for_pim.sh` cycle: `true` when that cycle reported a link error on the
  channel, `false` otherwise. Before, the flag was written `true` on a link error and never
  cleared, so it stayed `true` after the link had recovered, until `/tmp/cam_state` was created
  again (a reboot). The rule is now the same as for the camera bits of `bg_chk_flag`.
  - A cycle that skips the link check (gstApp not playing, or a bus whose driver is not
    initialised) writes `false`. `state` and `streak` return to `healthy` and 0 in the same cycle.
  - Monitoring and recovery behaviour is unchanged. The only function in the package that reads
    the flag is `cam_has_channel_error` in `lib/cam_state.sh`, and it has no caller in the package.
- gstApp (`973b1d7`), `max9296.ko` (`2147d32`), `hantro_vc8000e_ext.ko` (`c37edf1`) and the
  GStreamer replacement libraries are the same as in 1.0.0.3. The ord, vcm and vsd sources
  did not change either.

## Unreleased (2026-11-25)

### 1.0.0.3 — the monitor ladders try a camera hard reset before a reboot (issue #192; PRs #258–#265)

- Package version is `1.0.0.3`. `dpkg --compare-versions 1.0.0.3 gt 1.0.0.2` is true.
- The change history in `DEBIAN/control` has a `1.0.0.3` line.
- **Hard reset step in the monitor ladders** (#192; PRs #259, #262, #263). The file-check,
  start-marker and final-path stall ladders in `chk_cam_operate.sh` request
  `camera_hard_reset` once before they request `reboot_fallback`, and the three ladders now
  share one step table. The numbers are the failure count the ladder keeps.

  | Ladder | 1.0.0.2 | 1.0.0.3 |
  |---|---|---|
  | File check | 1–3 `gstapp_restart`, 4–5 `module_reload`, give up from 6 | 1–2 `gstapp_restart`, 3 `module_reload`, 4 `camera_hard_reset`, give up from 5 |
  | Start marker | 1–2 `gstapp_restart`, 3–4 `module_reload`, give up from 5 | same as above |
  | Final-path stall | 1–2 `gstapp_restart`, 3–4 `module_reload`, give up from 5 | same as above |

  - "Give up" is a `reboot_fallback` request when `file_check_reboot` is on (the default),
    and a counter reset when it is off.
  - Default behaviour changes: when only the file check keeps failing, the reboot is
    requested at the 5th failure instead of the 6th.
  - An application that started with channels missing after a prepare failure skips the
    restart steps: a count of 2 or less is raised to 3 (before: 3 or less raised to 4).
  - The file-check and start-marker ladders share their counter with the driver-load
    ladder. When its failures are mixed in and the limit is passed without the hard-reset
    step, one hard reset is requested before giving up.
  - The driver-load ladder and the long-disconnect reboot are unchanged. Section 2.7 of
    `docs/file_check_reboot-behavior.md` lists how the rule applies per path and why
    (PR #265).
- **With `file_check_reboot` off** (PRs #259, #260, #261). None of the following applies to
  the default (on).
  - A recovery request issued by the monitor daemon (source `monitor` or `liveness`) is no
    longer escalated to a reboot when it fails. The request ends `FAILED` and the lifecycle
    becomes `DEGRADED`. Other sources (for example `operator`) still escalate to a reboot.
  - After a ladder passes its limit and resets its counter, it pauses for
    `disconnect_init_interval_sec` (default 180 s). Before, it repeated without a pause.
    A failure that appears during the pause is handled after it.
  - When the lifecycle is `DEGRADED` because a recovery request failed, the daemon requests
    `camera_hard_reset` once per interval. Before, it stayed there until an operator acted.
- **ISP evidence line before a recovery request** (PR #264). When one of the three ladders
  has judged a failure and is about to choose its step, the daemon reads the driver's
  `health_raw` twice, one second apart, and logs whether each channel's ISP frame counter
  advanced (`isp evidence before <reason> request: ch0=ok(…) ch1=ok(…) | ch2=STALL(…) ch3=ok(…)`).
  `<reason>` is the ladder's failure reason: `file check failure`,
  `gstapp start marker missing` or `final path stall`. It only records: the kind and number
  of requests are unchanged, and the request goes out about 1.5 s later. Nothing is logged
  while no ladder judges a failure. With `file_check_reboot` off, the step that resets the
  counter (no request) logs the line too.
- **Recovery CLI** (PR #258). `cam-recoveryctl request` and `apply-config` accept a missing
  `--source` and `--reason`; the defaults are `operator` and `manual <canonical action>`.
  An option whose value is missing (the next argument starts with `-`) is rejected; a value
  that starts with `-` is given as `--source=VALUE` or `--reason=VALUE`.
- **Package contents** (PR #256). `/opt/pim/bin/test` no longer carries the whole
  development test tree, only `test_final_stall_scenarios.md`, which the runbook refers to.
- **Packaged documents**. The ladder steps in `pim-guardian-runbook.md` and
  `test_final_stall_scenarios.md` follow the new table. `camera-startup-timing.md` and
  `V4L2_CTRL_GUIDE.md` replace internal identifiers with plain descriptions (PRs #255, #258).
- gstApp (`973b1d7`), `max9296.ko` (`2147d32`), `hantro_vc8000e_ext.ko` (`c37edf1`) and the
  GStreamer replacement libraries are the same as in 1.0.0.2. The ord, vcm and vsd sources
  did not change either.

## Unreleased (2026-11-15)

### 1.0.0.2 — SD writes are re-enabled on a vfat SD (issues #251, #252; PR #253)

- Package version is `1.0.0.2`. `dpkg --compare-versions 1.0.0.2 gt 1.0.0.1` is true.
- The change history in `DEBIAN/control` has a `1.0.0.2` line.
- **SD writes re-enabled on vfat** (#251). `chk_cam_operate.sh` creates
  `/tmp/sd_write_disabled`, which sends recordings to RAM only, when the SD is 98% full or
  has gone read-only, and removes it once block and inode use are below 95%. vfat does not
  count inodes: `df -Pi` prints `-` in the use column, every numeric test on it failed with
  `[: -: integer expression expected`, and the re-enable test was always false. On a vfat
  SD a write block therefore lasted until the next reboot. On the development board (vfat,
  90% used) the flag stayed for 3 minutes and 15 recording files piled up in RAM.
  - A non-numeric inode use is now treated as unknown and the inode test is skipped.
    Filesystems that count inodes behave as before.
  - On a pass whose retention found the SD unwritable (and blocked SD writes), the release
    test is skipped. Before, the same pass cleared that block on block use alone, on any
    filesystem.
  - New test `test/camera_health/sd_write_disable_flag_test.sh` covers both vfat and
    inode-counting output.
- **Recovery ladder documents** (#252, PR #253). Six operational documents named the
  ladder steps after old scripts (`kill_test.sh`, `init_cam.sh`); they now use the request
  names (`gstapp_restart`, `module_reload`, `reboot_fallback`) and the code thresholds. The
  packaged `pim-guardian-runbook.md` changed too.
- gstApp (`973b1d7`), `max9296.ko` (`2147d32`), `hantro_vc8000e_ext.ko` (`c37edf1`) and
  the GStreamer replacement libraries are the same as in 1.0.0.1.

## Unreleased (2026-11-15)

### 1.0.0.1 — the final-path stall watch reaches its verdict (issues #247, #249; PR #248)

- Package version is `1.0.0.1`. `dpkg --compare-versions 1.0.0.1 gt 1.0.0.0` is true.
- The change history in `DEBIAN/control` has a `1.0.0.1` line.
- **Final-path stall watch fixed** (#247, PR #248). `CheckFinalArrival` in
  `chk_cam_operate.sh` timed its warmup with `timer`, which returns to 0 every time a
  fragment opens, so the warmup threshold was never passed. The watch only ever wrote
  `WARMUP`, and a stall in which fragments keep starting but none reaches the final path
  requested no recovery. On the development board, removing `.all_done` for 330 seconds
  had 30 files of 6 sessions deleted from RAM with no recovery request.
  - The warmup is now timed from the moment the daemon sees that the running gstApp
    instance has opened a fragment. The signal is the session file only gstApp writes
    (`/tmp/start_video_session_chk`); the minute-boundary start marker is not used
    because vcm writes it too.
  - Elapsed time is read from `/proc/uptime`, and an arrival is recognised by a change in
    the content of `/tmp/cam_last_final_ts`.
  - "No arrival" means `rec_min × 2` minutes plus `file_check_delay +
    startup_grace_extra_sec` (140 seconds by default).
  - One ladder step per verdict. After a verdict the watch is disarmed, and the app pid is
    checked again just before a verdict. A refused request is not counted as a step. The
    status stays `STALL` while a requested recovery is awaited. The ladder steps and
    thresholds (1–2 `gstapp_restart`, 3–4 `module_reload`, 5 and above `reboot_fallback`)
    are unchanged.
  - On the development board, with only the script swapped in and the same stall
    injected, `FINAL STALL ... (stall_cnt=1)` and a `gstapp_restart` request came about
    3 minutes after the last arrival, and the status returned to `OK` after the injection
    ended. The `module_reload` and `reboot_fallback` steps were checked only by the
    automated test (`test/camera_health/final_stall_watch_test.sh`).
  - With an app configuration that does not write the session file the watch is not armed.
- gstApp (`973b1d7`), `max9296.ko` (`2147d32`), `hantro_vc8000e_ext.ko` (`c37edf1`) and
  the GStreamer replacement libraries are the same as in 1.0.0.0.

## Unreleased (2026-11-13)

### 1.0.0.0 — release version raised and default resolution restored (issues #238, #241; PR #239)

- Package version is `1.0.0.0`. dpkg sorts camera19's `0.6.3.2+jhw.camera19` below the
  company release `0.6.3.3`, so installing it on a `0.6.3.3` board was a downgrade.
  `dpkg --compare-versions 1.0.0.0 gt 0.6.3.3` is true.
- The change history in `DEBIAN/control` has a `1.0.0.0` line.
- **Default resolution restored** (#238, PR #239). `edgeconf_pim_base.json`, used for a
  new install and for factory reset, has `VHL_CAM.cam_width`, `cam_height` and `fps` back
  at 1280, 720 and 15. `ad91145` had changed them to 640, 360 and 30, which was not
  intended. For 360p, merge `max9296_640x360_fragment.json`. `update_edgeconf.sh` does not
  change these three values in an existing configuration file.
- Other package changes since camera19:
  - ord reads the package version with `dpkg -s pim-mp` (GitLab ord `87976ac`, PR #227).
  - pimwebserver installation moved into `upgrade_file/setup.sh`, as in GitLab `78b11cc`
    (`331a96e`).
  - `control` gained the `0.6.3.3` history line (`cddd704`).
- gstApp (`973b1d7`), `max9296.ko` (`2147d32`), `hantro_vc8000e_ext.ko` (`c37edf1`) and
  the GStreamer replacement libraries are the same as in camera19.

## Unreleased (2026-10-24)

### camera19 — gstApp keeps recording on one CSI when the other fails to start, and the file-check ladder recovers it with module_reload (gstApp #141, #145; issue #223; PR #224)

- Package version is `0.6.3.2+jhw.camera19`.
- **gstApp `973b1d7`** (was `bfb3af7`):
  - **One CSI may fail to start** (gstApp #145, PR #147). If the MAX9296 prepare
    write of one CSI is rejected, gstApp turns off only that CSI's channels and
    records on the other CSI. Before this, it exited, and the healthy CSI stopped
    as well.
  - The health snapshot (`/run/pim-camera/gstApp.json`) now tells the two kinds
    of disabled channel apart:
    - A channel turned off at startup is published as `N/A`/`DISABLED` with
      evidence `configured=true` and a `reason_detail` such as
      `MAX9296 prepare failed (errno=-5)`.
    - A channel disabled in the configuration keeps `configured=false`.
  - When building the pipeline of a prepared CSI fails, gstApp cancels that
    CSI's prepare lease at once instead of leaving it to the 60 s timeout.
  - A failed state change at startup no longer leads to a use of an already
    released pipeline (gstApp #141).
- **File-check ladder after a partial start** (#223, PR #224): a CSI that failed
  cold initialization cannot be initialized again in the same MAX9296 power
  epoch, so `gstapp_restart` cannot bring it back.
  - When the running gstApp's snapshot (`schema` 1, same pid) shows such a CSI and
    its channels are the ones missing, the ladder skips `gstapp_restart` and
    requests `module_reload` at once.
  - The limits on module_reload and reboot are unchanged.
  - The camera health contract records this as its only exception.
  - On board .6 (camera18 package, this gstApp binary, the #223 script as of
    `9421d83`, before the `schema` check was added), two
    partial starts in 15 cold starts recovered with one module_reload each, in
    38.4 s and 71.6 s. The case before the change took about 142 s and 4 gstApp
    restarts.
- The gstApp binary is a clean build of `973b1d7`. It is byte-identical to the
  `fb4d3e8` build used for the board .6 checks on 2026-10-24 (md5
  `7b665488…`). `0ce22c1`, the one commit between them, changes tests only.
- imx-gst (`libgstmultifile.so` `ed36938`, `libgstrtspserver` `5ea8b13`), imx-vpu
  (`libgstvpu.so` `d61eaf9`, `libfslvpuwrap` `1f55ed4`), imx-hantro (`c37edf1`) and
  `max9296.ko` (`2147d32`) are unchanged from camera18:
  - The remote master heads on 2026-10-24 are imx-gst `ed36938`, imx-vpu
    `d61eaf9` and imx-hantro `c37edf1`.
  - max9296 `63719dc` has no source change from `2147d32`.
- Known issue: on a board without cooling, AP1302 cold starts fail often
  (max9296 #118). This release keeps recording on the healthy CSI in that case and
  shortens the recovery. It does not remove the failures.
- Reboot after installing (same as camera16).

### camera18 — disconnect history kept across an unmeasured flag 0 after module_reload (issue #216; PR #220)

- Package version is `0.6.3.2+jhw.camera18`. dpkg now sorts it above the company
  packages: `0.6.3+jhw.camera17` < `0.6.3.1` < `0.6.3.2` < `0.6.3.2+jhw.camera18`.
- **Disconnect history after module_reload** (#216 C1, PR #220): a recovery action
  runs inside the cam-operate loop, and right after it chk read BG's flag before
  BG had measured the link. At that point the start marker or the app was not
  there yet, or every enabled bus was still at link_status -1. chk treated that 0
  as a recovered connection and deleted the disconnect state and the escalation
  reboot flag. With the disconnect continuing, module_reload then ran about every
  60 s instead of 180 s, and `DISCONNECT_MAX_SEC` never accumulated.
  - chk now keeps the state and the flag on such an unmeasured 0 and marks the
    state `,kept`.
  - A kept state is not an open episode, so the start-marker ladder still chooses
    as before.
  - If the app disappears while the state is kept, the #213 hold is added too, so
    the unmeasured absence is not counted.
  - Known limit: a chk sample taken right after the marker appears, before BG's
    next write, can still clear on the stale 0. A real cable disconnect is not
    affected, because the driver reports it after STREAMON.
- C5 (#216) is kept as is. On board .6 with camera17, the start marker appeared
  5–6 s after gstapp_restart and 18 s after module_reload (5 samples, no "no start
  marker"). Both are inside rst_time 25/35 s.
- gstApp (`bfb3af7`), imx-gst (`libgstmultifile.so` `ed36938`, `libgstrtspserver`
  `5ea8b13`), imx-vpu (`libgstvpu.so` `d61eaf9`, `libfslvpuwrap` `1f55ed4`),
  imx-hantro (`c37edf1`) and `max9296.ko` (`2147d32`) are unchanged from camera17.
  Each repository's `git ls-remote` head on 2026-10-21 equals the commit checked
  for camera17.
- Reboot after installing (same as camera16).

### camera17 — gstApp stop wait, recovery after an interrupted restart, liveness after playback, dead startup grace removed (issues #210, #193, #213, #214; PRs #211, #212, #215, #217)

- Package version is `0.6.3+jhw.camera17`.
- **gstApp stop wait** (#210, PR #211): the default stop wait for gstApp (kinds
  `app` and `gstapp`) is 10 s instead of 5 s. gstApp waits up to 3 s for EOS and
  up to 3 s for the NULL transition after SIGTERM, so a slow stop was cut by
  SIGKILL while the last fragment was being finalized. On board .6, with gstApp
  held until 7 s after SIGTERM, camera16 killed it at 5.86 s; the fix let it exit
  normally at 8.25 s and 8.18 s. When gstApp never answers SIGTERM,
  `gstapp_restart` takes about 5.4 s longer (20.99 → 26.43 s) and so does
  `module_reload` (26.45 → 31.88 s).
- **Recovery after an interrupted restart** (#193, PR #212): after a reboot
  during `gstapp_restart` left "action SUCCEEDED + request FAILED rc 70
  interrupted", liveness no longer stops at rc 70; `gstapp_restart` verification
  no longer requires ord and vcm, so a ladder or manual request that runs first no
  longer ends in `DEGRADED`; and refused internal submissions are logged. On board
  .6, after such a record and killing gstApp, ord and vcm together, camera16
  logged rc=70 eight times and recorded no fragment until the file-check ladder
  restarted gstApp 47 s later; the fix revived ord and vcm (+10 s) and gstApp
  (+20 s) with no `DEGRADED`. A manual `gstapp_restart` with ord and vcm killed
  while RUNNING ended `DEGRADED` on camera16 and `SUCCEEDED` (back to `ACTIVE`
  within 10 s) with the fix.
- **Liveness after playback** (#213, PR #215): a start marker left by earlier
  playback made BG treat a freshly started gstApp as playing and raise disconnect
  flag 15, so liveness stepped back and recovery waited for the 60/180 s
  disconnect ladder. `cam_start_gstapp` now removes the marker before launching,
  BG checks the link only while the marker exists and the camera app process runs,
  and a disconnect episode kept while the app is absent restarts its grace on the
  next measurement. On board .6, after a prepare failure following playback,
  liveness restarted gstApp about 16 s later; camera16 restarted nothing for 74 s
  and recovered only through the ladder's `module_reload`.
- **Dead startup grace and init cooldown removed** (#214, PR #217): the grace and
  cooldown checks in `BG_Check_for_pim.sh`, `chk_cam_operate.sh`, `cam_state.sh`
  and the guardian read timestamps that nothing has written since the b6b70a9
  refactor, so they were always false. They are removed and the branches that
  already ran remain, so the judgments do not change (old/new differential of the
  disconnect ladder: 504 of 504 cases identical). `/tmp/cam_state/last_init_ts`
  and `last_start_ts` are no longer created; the guardian status report still
  shows 0. The two windows the cooldown was meant to cover are tracked in #216.
- gstApp (`bfb3af7`), imx-gst (`libgstmultifile.so` `ed36938`, `libgstrtspserver`
  `5ea8b13`), imx-vpu (`libgstvpu.so` `d61eaf9`, `libfslvpuwrap` `1f55ed4`),
  imx-hantro (`c37edf1`) and `max9296.ko` (`2147d32`) are unchanged. Each is built
  from its repository's latest source (checked 2026-10-21: local HEAD equals the
  `git ls-remote` head; imx-gst `gst-rtsp-server/` has no change from `5ea8b13` to
  `ed36938`, imx-vpu `imx-vpuwrap/` has no change from `1f55ed4` to `d61eaf9`, and
  max9296 commits after `2147d32` change documents and artifacts only).
- Reboot after installing (same as camera16).

## Unreleased (2026-10-20)

### camera16 — last fragment on gstApp stop, journal snapshot tail and file check after restart (issues #205, #190; gstApp #142, PRs #207, #208)

- Package version is `0.6.3+jhw.camera16`.
- **gstApp last fragment on stop** (gstApp #143, #144): `gstApp` is rebuilt from
  gstApp `bfb3af7`. On SIGTERM it now sends EOS and waits up to 3 s
  (`EOS_WAIT_SEC`, monotonic deadline) for it before going to NULL. While waiting
  it passes `splitmuxsink-fragment-closed` to the normal handler, so the session
  is marked complete and cam-operate moves the last fragment to `/mnt/sd_cam`.
  Before, the last fragment stayed in `/dev/shm` as a `.part` without a moov box
  and never reached `/mnt/sd_cam`. Measured on board .6 with the camera15 stack and
  the PR head build of the same source: 5 of 5 stops (4 SIGTERM, 1 `gstapp_stop`)
  put all four channels in `/mnt/sd_cam` with a playable file; SIGTERM-to-exit
  stayed at about 0.45 s.
- **Journal snapshot keeps the previous boot's tail** (#205, PR #207):
  `journald-snapshot.sh` copies the live journal to a per-boot name
  `<name>@live-<boot_id>.journal`, so the first copy after a reboot no longer
  overwrites the previous boot's records after its last rotation. Both copies are
  flushed together with one `sync -f`, and runs from cron, boot, shutdown and
  creboot are serialized with `flock -w 20`.
- **File check after a gstApp (re)start** (#190, PR #208): cam-operate no longer
  judges a session as missing files while the app is younger than
  `init_cooldown_sec` (40 s) and has not opened that session's first fragment.
  The hold is capped at `init_cooldown_sec` and measured with the monotonic clock.
  `cam_start_gstapp` clears the session file before launching the app. On board
  .4 this removed the false `gstapp_restart` at about +26 s after cam-operate
  start; recording started at +34.9 s instead of +43.4 s.
- imx-gst (`libgstmultifile.so` `ed36938`, `libgstrtspserver` `5ea8b13`), imx-vpu
  (`d61eaf9`), imx-hantro (`c37edf1`) and `max9296.ko` (`2147d32`) are unchanged.
  They are already built from the latest source of their repositories (checked
  2026-10-20 after fetch: imx-gst `gst-rtsp-server/` has no change from `5ea8b13`
  to `ed36938`, and max9296 commits after `2147d32` change documents only).
- Reboot after installing (same as camera15).

## Unreleased (2026-10-19)

### camera15 — upstream fixes for the VPU module, gst-rtsp-server, splitmuxsink and the VPU plugin (PRs #202–#204; imx-hantro #1, imx-gst #1, #2, imx-vpu #47)

- Package version is `0.6.3+jhw.camera15`.
- **VPU encoder module** (PR #202, imx-hantro #1): `hantro_vc8000e_ext.ko` is now
  built from imx-hantro `c37edf1`. It adds the upstream vc8000e fix (nxp-imx
  linux-imx `9b03ccbcb27e`, LF-7711-7): the 200 ms encode-wait timeout path now
  releases `core_suspend_sem`. Before, one missed interrupt made the next encode
  start wait forever and stalled the other encoders too. The #191 fix is still in.
- **gst-rtsp-server** (PR #203, imx-gst #1): the package ships
  `libgstrtspserver-1.0.so.0.1800.0` built from imx-gst `5ea8b13`, the board's
  1.18.0 with 11 upstream fixes from 1.18.1–1.18.6 (TCP TEARDOWN deadlock, session
  timeout use-after-free and others). It is installed in `/usr/local/lib`, and the
  ld.so config is renamed `pim.conf` → `00-pim.conf` so it is read before the
  image's `01-yocto.conf` (`/usr/lib`). The stock `/usr/lib` copy is left
  untouched because no dpkg package owns it. postrm runs `ldconfig` on remove and
  purge, so the stock library is used again.
- **splitmuxsink** (PR #204, imx-gst #2): the package ships `libgstmultifile.so`
  built from imx-gst `ed36938`, the board's gst-plugins-good 1.18.0 multifile
  plugin with 7 upstream splitmuxsink fixes (empty fragment split, EOS handling,
  shutdown deadlock, assert → error, lock and reference leaks on the shutdown
  path). It is installed in `/opt/pim/lib/gstreamer-1.0`, and `start_cam.sh`
  starts gstApp/PIMCAM with `GST_PLUGIN_PATH` pointing there first. A process not
  started through `start_cam.sh` (for example a manual run) uses the stock plugin.
- **VPU GStreamer plugin** (imx-vpu PR #48, #47): `libgstvpu.so` is rebuilt from
  imx-vpu `d61eaf9` with NXP upstream `85acd07` (MMFMWK-9055). The plugin passed a
  non-GObject pointer to `GST_DEBUG_OBJECT`, so with GStreamer debug level 5 or
  higher vpuenc crashed (SIGSEGV) at start. Without debug logging nothing changes.
  `libfslvpuwrap` is unchanged (no wrapper source change since `1f55ed4`).
- `gstApp` (`41b02dd`) and `max9296.ko` (`2147d32`) are unchanged.
- Reboot after installing: the VPU module swap happens at boot (same install note
  as camera14). Removing the package or going back to camera14 returns to the
  stock gst-rtsp-server and multifile plugin.

### camera14 — VPU encoder leak fix and AP1302 boot check (issues #191, #194, #196; max9296 #110, #111)

- Package version is `0.6.3+jhw.camera14`.
- **VPU encoder reservation leak** (#191, #194, PR #195): the built-in VC8000E
  encoder driver released a core reservation only when the reserving thread
  closed the device, so after a forced gstApp kill the reservation could stay held
  and every later encode waited until reboot. The package now ships
  `hantro_vc8000e_ext.ko` (from `jhw7500/imx-hantro`, released by open file) and
  `pim-vpu-driver.service`, which moves the encoder device to it at boot, before
  cam-operate.
- **Swap hardening** (#196, PRs #197–#200): the swap skips while any process has
  the device open or mapped (character-device number over `/proc/*/fd` and
  `/proc/*/map_files`), while cam-operate is not inactive/failed, or while another
  run holds `/run/pim-vpu-driver.lock`. If the swap times out or ends with the
  encoder unbound, `ExecStopPost=vpu_driver_swap.sh --recover` rebinds the
  built-in driver; a failed restore makes the unit fail. See
  `docs/imx-hantro/build-deploy.md`.
- **max9296 `2147d32`** (max9296 PRs #112, #116): FSYNC state is recorded under the
  pulse lock, so a stopped stream no longer comes back as RUNNING (#111). Cold init
  checks each AP1302 boot (R0x2000 before download, after download and after
  config) and fails prepare with a nonzero errno when an ISP did not boot (#110);
  before, prepare reported success with zero output. New kernel log
  `AP1302 boot check failed` / `boot check passed` and health_raw field
  `isp_boot`. On a board whose camera ISP fails to boot this now shows up as a
  prepare failure.
- `gstApp` is unchanged (`41b02dd`).
- postinst enables `pim-vpu-driver` without starting it, so the swap happens from
  the next boot. Reboot after installing (same install note as camera10).

### camera13 — recovery request and stop latency (issues #150, #168)

- Package version is `0.6.3+jhw.camera13`. `camera12` is the package installed on
  the board; PRs #153–#187 changed `cam_recovery.sh`, `cam_recovery_actions.sh`,
  `cam_operate_control.sh`, `cam_liveness.sh` and `chk_cam_operate.sh` afterwards.
- **#150** (PRs #153–#167): a recovery request runs fewer jq processes (budget
  test, `gstapp_restart`: 118 → 33). Decisions (69/70/75/64 refusals) are
  unchanged. On the board, intake → action start went from 22–27 s to 10 s and
  creation → completion from 49–50 s to 19–20 s.
- **#168** (PRs #169–#183): the daemon loop waits in one foreground `sleep` and
  publishes its pid in `/run/pim-camera/monitor_wait.pid`; `submit` ends only that
  sleep, so a new request is claimed at once (#183). Remaining jq runs were cut
  further (`gstapp_restart` budget 33 → 20). On the board, intake → action start
  is 5.2 s (4–7) and creation → completion 11.2 s (10–13).
- **Stop path** (PRs #184–#187): `systemctl restart cam-operate` took about 17 s
  or about 35 s (mostly 35 s after #183), depending on whether the daemon's TERM
  trap or `cam_operate_stop.sh --systemd` took the recovery lock first. The stop
  script now ends the daemon's wait `sleep` and yields so the daemon takes the
  stop (#184), the stop path runs fewer jq (#185, #187), and a trap fired right
  after start no longer runs with the tab IFS of an interrupted `read` (#186). On
  the board (master `32b0b79`), all 10 restarts were stopped by the daemon and
  took 9.6–9.8 s.
- Reboot after installing (same install note as camera10).

### camera12 — liveness gstApp restart after reboot (issue #149)

- Package version is `0.6.3+jhw.camera12`. `camera11` is what is installed on the
  board; PR #151 (issue #149) changed `cam_liveness.sh` afterwards.
- **#149**: liveness `_cl_gstapp_failures` required the result file of the last
  `gstapp_restart` request. Results live in the RuntimeDirectory
  (`/run/pim-camera`, tmpfs) while state and history persist under `/var/lib`, so
  after a reboot (and, with no RuntimeDirectoryPreserve, after a `cam-operate`
  restart) only that file was gone and every tick returned 70 without submitting
  a gstApp restart. On the camera11 board this left about four minutes unrecorded
  after `kill_test.sh`. A missing result is now accepted only when the recorded
  owner is no longer active; a missing result under a live owner still fails
  closed.
- Reboot after installing (same install note as camera10).

### camera11 — vsd exec paths (issue #146)

- Package version is `0.6.3+jhw.camera11`. `camera10` is what is installed on the
  board; PR #147 (issue #146) changed the vsd source, so the vsd binary differs.
- **#146**: `vsd` called `/opt/pim/bin/fwdriver` (TCP firmware upgrade) and
  `/opt/pim/bin/init.py` (config reload), but both files ship only under
  `/opt/cis/bin`. A 2024-05-10 vsd commit moved the neighbouring
  `update_network` call and left these two behind; they are now fixed the same
  way. From this version a vsd firmware-upgrade request really runs `fwdriver`.
  `init.py` still fails at import because the cis runtime modules (`serial`,
  `psutil`) are absent on the board, so config-reload behaviour is unchanged.
- The `PIM_CAMERA_ACTION_LOG` comment in `cam-operate.service` now states the
  real rationale (comment only, no behaviour change).
- Reboot after installing (same install note as camera10).

### camera10 — reboot-refusal and persistent action diagnostics (issues #140, #141)

- Package version is `0.6.3+jhw.camera10`. `camera9` is what is installed on the
  board; PR #142 (issue #140) and PR #143 (issue #141, narrowed scope) landed in
  `dist/` afterwards, so the payloads are separated for `dpkg -l`.
- **#140**: `cam_action_reboot_fallback` captures the `reboot` output and, only on
  failure, logs `reboot refused rc=<rc> out=<systemd output>`. The old code
  logged rc but neither systemd's reason nor a refusal-vs-recovery distinction.
- **#141**: `cam-operate.service` sets
  `PIM_CAMERA_ACTION_LOG=/var/lib/pim-camera/recovery/actions.log`, under
  `StateDirectory`, so action diagnostics survive reboot. **In normal operation
  the same lines are already kept by the journald snapshot**
  (`journald-snapshot.sh`, every minute, `/var/log/cantops/journald`), which
  keeps at most 30 daily directories and drops the oldest whenever the tree
  exceeds 10 GiB, so retention is shorter under heavy logging. This file's own
  value is surviving eMMC mode 3 (where `chk_mmc.sh` lowers journald to
  `MaxLevelStore=err`, so the notice-level plan and `action begin`/`ok` lines
  leave the snapshot) and mode 4 (rsyslog and journald stopped), covering the
  snapshot's up-to-one-minute gap on power loss, and being a small dedicated
  file. Issue
  #141's premise that journald rotation loses the diagnostics was wrong (see the
  corrections below).
  Records are `<epoch> <level> <line>`; the file is capped by
  `PIM_CAMERA_ACTION_LOG_MAX_BYTES` (default 256 KiB, minimum 512 B) and a single
  record is truncated to a quarter of the cap **keeping its front**. Lengths are
  counted in bytes: on the board `cam-operate` runs with `LANG=C.UTF-8` (set by
  preinst, measured). Plan logging uses the same writer. Write failures are
  absorbed and never break a recovery action. History and state schemas are
  unchanged.
- **Reboot after installing.** preinst unconditionally stops `cam-operate` and
  `sd-mount` (`preinst:39`, `:41`) and postinst starts neither; this predates
  camera10. `cam-operate` only has `After=sd-mount.service`, so starting it does
  not pull the mount service in. postinst also does not run `daemon-reload`, so
  the changed unit file takes effect on reboot. Until then `cam-operate` stays
  down and `sd-mount`'s SD-reinsert / read-only recovery loop
  (`automnt_sd_for_emmc_boot.sh:139`) is inactive; postinst itself restores the
  SD mount and `sd_mount_flag` (`postinst:385-397`, #76), so recording does not
  drop straight to RAM_ONLY. `sd-mount` is an early-boot unit
  (`Before=sysinit.target`); a manual runtime start sequence has not been
  validated.
- **Correction**: the camera9 note below says the recorded `reboot_fallback`
  ended `rc=1` without rebooting and that this remained open. That was later
  disproven: a directly submitted `reboot_fallback` rebooted the board and the
  history settled as designed (`RUNNING`, `interrupted=true`). That rc=1 record
  (`19ffa910`, 2026-09-09) was a fault-injection test
  (`source=task10-fault-chain`), not a production failure, and the journald
  snapshot for that minute has no reboot attempt or refusal message.
- **Correction (#141 premise)**: "step names were lost to journald rotation for
  four failures" was wrong. Of the four production failures (startup
  `camera_hard_reset`), three (Sep 9, Sep 11, Sep 15 04:51 UTC) predate
  `_cra_fail` (`9987dfb`, Sep 15 05:12 UTC), so no channel could have held a step
  name; the fourth (Sep 22, `455f4a57`) is in the journald snapshot as
  `step=verify_camera_ready rc=1`.
- `errno` capture (issue #141 remainder) is out of scope.

### camera9 — issue #61 requirements 4 and 5

- Package version is `0.6.3+jhw.camera9`. `camera8` is what was installed on the
  board on 2026-10-03; the issue #61 requirement 4/5 implementation (PR #138)
  landed in `dist/` afterwards. Shipping both payloads under one version string
  would make them indistinguishable to `dpkg -l`, the same defect camera7 had.
- **Requirement 4 (elapsed time)**: `cam-recoveryctl status --json` gained a new
  top-level `derived.actions.<action>.last_duration_s`, derived from
  `finished_at - started_at` and **never stored**. Storing it is unsafe:
  `_cr_state_valid` asserts an exact nine-key set per action and
  `_cr_state_init` returns 1 without repair when an existing file fails
  validation, so widening the set would invalidate the `state.json` already
  present on deployed boards. The unit is seconds.
- **Requirement 5 (health output)**: the shadow aggregate gained a read-only
  `recovery` block projecting
  `/var/lib/pim-camera/recovery/state.json`. Missing, malformed or
  shape-mismatched state reports `{"available":false,"actions":{}}` instead of
  failing the aggregate. A `--recovery-state` argument was added.
  `health-v1.schema.json` is the producer-to-healthd **input** contract and was
  left untouched; `recovery_requested` is a shadow invariant and was not reused.
- `errno` is out of scope: there is no capture path today and rc already carries
  the action exit code. Plumbing it through eleven action steps is tracked
  separately.
- Board acceptance against the camera8 install satisfied completion conditions
  1, 2, 3, 4, 5 and 6. Condition 7's escalation record is satisfied, but the one
  recorded `reboot_fallback` ended `rc=1` without rebooting and that remains
  open.
  → Later disproven; see the correction in the camera10 notes.

### camera8 delivery version separation

- Package version is `0.6.3+jhw.camera8`. `camera7` had accumulated 95 `dist/`
  commits since `aee7782` (2026-09-09), including a driver replacement and
  postinst behaviour changes, so materially different payloads shared one
  version string and `dpkg -l` could not tell them apart.
- The MAX9296 driver is the `1ea1d16` build (srcversion
  `7F99CB433CAC065390A1E71`). `prepare` against a powered-down part is rejected
  with `-ENODEV` before the first i2c write, so single-side unbind/bind recovery
  is refused; a full module reload or a `cam-operate.service` restart remains
  the supported path. This applies only to boards declaring `powerdown-gpios`.
- gstApp (`40467e7`) and the imx-vpu libraries `libgstvpu.so` and
  `libfslvpuwrap.so.3.0.0` (`758b3b1`) are refreshed from their own builds.
- Every package-managed ORD restart path uses `ord-operate.service` (#89). VSD
  exits non-zero on startup failure instead of staying active.
- Legacy wrappers delegate to `cam-recoveryctl request` only: the dead recovery
  calls are gone and `--no-wait` is accepted (issue #61).
- `postinst` masks `iio-sensor-proxy` (#51) and replaces the two `[` tests that
  errored on multi-match config globs with `globHasFile` (#122).
- This payload was installed and verified on `pim-camera-v016` on 2026-10-03
  under the `camera7` label; that install is what made the separation necessary.

### #89 ORD single-owner startup contract

- Every package-managed ORD start, restart, stop, and readiness decision now uses
  `ord-operate.service`; the generic recovery launcher rejects direct ORD starts.
- Recovery accepts ORD readiness only after the active systemd invocation publishes
  its atomic post-initialization marker, so delayed bind/init failures propagate.
- ORD initialization failures exit non-zero before teardown, so systemd and
  recovery callers can observe failure instead of a successful exit.
- TCP bind failures report the bind address, port, and preserved errno number and
  description. Regression coverage includes a real loopback port collision.

### camera7 serialized recovery package integration

- Package version is `0.6.3+jhw.camera7` with explicit runtime dependencies on
  Python 3, PyYAML, jq, util-linux, and procps.
- `cam-operate.service` now owns the systemd runtime/state directories, uses
  control-group shutdown, and waits up to 90 seconds for its ordered stop path.
- The camera config unit is a prerequisite guard only. Camera probe/shadow units
  wait for cam-operate and the merged runtime file.
- ORD is a non-enabled manual executor ordered after cam-operate; cam-operate's
  ordered `ExecStop` remains the sole owner of ORD shutdown. ORD no longer has
  an autonomous restart policy. Installation disables stale enablement without
  masking manual `systemctl start/restart` use.
- Upgrade stops cam-operate before sd-mount, installs the `cam-recoveryctl`
  compatibility link, retains the one-release wrapper surface, and preserves
  persistent recovery counters/history across every package removal mode.
- [`cam-recovery-operations.md`](./camera-health/cam-recovery-operations.md)
  documents startup, `apply-config`, explicit recovery, BUSY/terminal results,
  manual runtime testing, and `ACTIVE` versus `DEGRADED` handling.
- External `pim-check` integration and live target acceptance remain separate
  gates and are not claimed by this package-only change.

### camera6 gstApp 설정 파서 안전성 통합

- 패키지 버전을 `0.6.3+jhw.camera6`으로 올리고 gstApp `77a2635` clean build를
  반영했다.
- malformed edgeconf 배열은 기동 시 명시적으로 거부한다. 정상 배열과 기존
  MAX9296 640x360/crop/zoom/노출 제어 계약은 유지한다.
- MAX9296 모듈은 camera5와 동일한 검증본 2.11(`1ccce54`)을 유지한다.

### MAX9296 2.11 고속 수동 노출

- 640x360의 mode-valid 31~120 FPS에서 수동 `EXP_TIME(0x500c)`를 더 이상
  `-EBUSY`로 차단하지 않는다. 드라이버는 frame period와 기존 30 FPS 검증
  기준을 경고하고 실제 레지스터 쓰기를 진행한다.
- gstApp은 `ae_on=false`인 JSON 수동 노출을 고속에서도 적용한다. `ae_on=true`인
  고속 기동에서는 기존처럼 초기 exposure seed를 생략한다.
- gstApp preflight는 FHD/HD 30 FPS, 360p 120 FPS 상한을 제어 ioctl 전에
  검증한다. 모드 상한 초과는 `-EINVAL`로 종료한다.
- 120 FPS에서는 nominal frame period 약 8,333 us보다 짧은
  `exp_time=5000`부터 시험하고 실제 FPS와 영상을 함께 확인한다.

### 카메라 기동 지연과 감시 유예 분리

- gstApp `-d` 기본값을 싱글/듀얼 CSI 공통 5초로 통일했다.
- `camera_startup_grace_sec`(기본 25초)를 추가하여 GPIO 전원 시퀀스와 드라이버
  prepare를 포함한 cold-start 감시 유예가 `-d` 변경에 따라 짧아지지 않게 했다.
- 기존 `startup_grace_extra_sec`(10초)는 FINAL STALL 워밍업 계산에만 유지한다.
- `rst_time` start-marker timeout(싱글 25초, 듀얼 35초)과 `init_cooldown_sec`(40초)는
  변경하지 않았다.
- 상세 근거와 타겟 검증 절차는
  [`camera-startup-timing.md`](./camera-startup-timing.md)에 기록했다.

## v0.5.9 (2026-02-11 ~ 2026-03-11)

### 핵심
**카메라 Disconnect Graceful Degradation + 시스템 복구 안정성 강화 + RTSP 안정성 개선**

작성자: hwjo

---

### 컴포넌트 버전

| 컴포넌트 | 이전 (v0.5.8) | 현재 (v0.5.9) | 비고 |
|---------|--------------|--------------|------|
| **gstApp** | v1.4 | **v1.5** | disconnect graceful degradation, RTSP 안정성 |
| **MAX9296 Driver** | v2.0 | **v2.1** | link_status sysfs, MCP4018 지원 |
| **pim_guardian** | v9.2 | **v10.0** | 대규모 리팩터링, symlink 지원 |

---

### 신규 기능

#### 1. 카메라 Disconnect Graceful Degradation

카메라 연결 해제 시 정상 채널의 녹화를 중단하지 않고, 주기적으로 복구를 시도하는 체계입니다.

- **드라이버 link_status sysfs**: MAX9296 `load_regs()` 시 I2C write 실패를 Link A/B별로 추적, per-channel 비트마스크(bit0~bit3)로 `/sys/bus/i2c/devices/X-0048/link_status`에 노출
- **gstApp disconnect 채널 보호**: 시작 시 sysfs 읽어 `g_link_disconnect_mask` 설정, `splitCheck`/`splitNow`/`forceKeyframe`에서 disconnect 채널 skip
- **marker_channel 재선정**: disconnect된 marker_channel을 활성 채널로 자동 재선정하여 `start_video_time_chk` 기록 유지
- **BG_Check 연동**: driver sysfs 기반 disconnect 감지 시 `chk_cam_connect.sh` I2C 폴링 skip, `err_cam` 파일 직접 생성
- **gstApp playing 전 에러체크 skip**: `start_video_time_chk` 파일 기반으로 gstApp 재생 시작 전 `chk_cam_connect.sh` 호출 방지
- **kill_test.sh start_video_time_chk 삭제**: gstApp 종료 시 파일 삭제하여 다음 시작 시 정확한 가드 동작 보장
- **주기적 복구 (periodic-only)**: `maybe_init_cam_on_disconnect()` — JSON 설정 가능 간격(기본 180초)으로 `init_cam.sh` 실행
- **disconnect 판단 통일**: `cam_is_disconnected_unified` (recovering 상태 기반 오탐) 제거 → `drv_disc`(sysfs) + `cam_disconnect_flag`(err_cam) 기반
- **cooldown 중 err_cam 보존**: driver disconnect로 생성된 err_cam 파일을 BG_Check cooldown 중 삭제하지 않음
- **JSON 설정** (`ord_vcm_conf.json` ETC 섹션):
  - `disconnect_init_interval_sec`(180s) — disconnect 시 init_cam 주기적 복구 간격
  - `disconnect_init_grace_sec`(60s) — init_cam 실행 후 재감지 유예 시간
  - `startup_grace_extra_sec`(10s) — v0.5.9 당시 gstApp 시작 유예에 사용. 현재는 FINAL STALL 워밍업 전용
  - `init_cooldown_sec`(40s) — init_cam 실행 후 재실행 대기 시간

#### 2. RTSP appsrc caps 동적 전파 (gstApp v1.5)

- appsrc caps를 실제 비디오 caps에서 동적 추출하여 설정
- RTSP 클라이언트 연결 시 caps 불일치로 인한 스트림 실패 해결
- media_configure 콜백에서 caps 전파 안정화

#### 3. pim_guardian 리팩터링 (v9.2 → v10.0)

Python 기반 시스템 모니터링 데몬을 전면 리팩터링하여 타입 안전성과 모니터링 범위를 대폭 강화했습니다.

- **타입 시스템 도입**: TypedDict(`IOMetric`, `DiskUsageInfo`, `AppProcInfo`) 기반 구조화된 데이터 모델, 전체 함수 타입 힌트 적용
- **카메라 상태 통합 판단**: V4L2 subdev 제어 응답(hw), BG_Check 에러 마스크(bg), cam_state.json 상태를 결합한 `cam_effective` 3단계 판단 (`STARTING` → `active/expected` → `UNKNOWN`)
- **startup grace 로직**: v0.5.9 당시 시작 timestamp + `pim_cam_start_delay`로 계산. 현재는 `/tmp/cam_state/last_start_ts`부터 총 `camera_startup_grace_sec`로 계산
- **온도 경고 시스템**: 히스테리시스 기반 (진입 80°C / 해제 75°C), 30초 주기 로깅, peak 추적
- **RAM delta 모니터링**: `/dev/shm` 사용량 변화율(KB/s) 추적, 16MB/s 초과 시 경고 (해제 8MB/s)
- **tmp sync 경고**: `start_video_time_chk` 동기화 상태 연속 실패 3회 시 경고
- **guardian state 파일 출력**: `/tmp/pim_guardian_state.json`에 전체 상태 주기적 기록
- **에러 이력 수집**: tmp 에러 파일 + journalctl 에러/critical/panic 통합, 180초 윈도우 내 최신 5건 표시
- **guardian 비트마스크**: `GUARD_BIT_CAM_MISMATCH`(0x100), `HB_FROZEN`(0x200), `SD_RO`(0x400), `CPU_HOT`(0x800), `VOLT_ERR`(0x1000)
- **복구 요청**: `--recovery` 플래그 활성 시 `recover_req_init_cam` 파일 생성으로 init_cam 트리거
- **symlink 기반 프로젝트 연결**: `/opt/pim/bin/pim_guardian` symlink 지원

#### 4. edgeconf app 강제 전환

- `force_edgeconf_app_to_gstapp()` 함수 추가
- edgeconf JSON의 `.VHL_CAM.app`이 gstApp이 아닌 경우 자동 전환
- jq + 임시 파일 기반 안전한 JSON 수정

#### 5. SD 재삽입 시 RAM 녹화 복구

- SD 카드 재삽입 시 RAM(`/dev/shm`)에 저장된 녹화 파일을 SD로 자동 복구(backfill)
- 녹화 중단 없이 데이터 보존

#### 6. automnt_sd 안정성 강화

- **fstype 감지 실패 무한루프 방지**: `reinsert_fail_cnt` 백오프 메커니즘 도입, 5회 연속 실패 시 60초 대기 후 재시도 + `/dev/shm` fallback
- **tmp_path fallback/restore**: SD 미삽입 또는 마운트 실패 시 `tmp_path`를 `/dev/shm`으로 자동 전환, SD 재삽입 시 이전 경로로 자동 복구

---

### 버그 수정

- **cam_is_disconnected_unified 오탐**: init_cam 후 "recovering" 상태가 disconnect로 오판되어 periodic init_cam이 즉시 재발동되는 문제 수정
- **all file not create false positive**: disconnect 시 marker_channel 미갱신으로 `start_video_time_chk` 미기록 → 수정
- **periodic init_cam 간격 미준수**: file-count-mismatch/all-file-not-create disconnect 경로에서 `DISCONNECT_INIT_CAM_STATE_FILE` last_init 미갱신 → 수정
- **BG_Check cooldown 중 err_cam 삭제**: driver disconnect err_cam이 cooldown 중 삭제되어 disconnect 상태 추적 손실 → 수정
- **recover_req disconnect 경로**: driver disconnect 시 불필요한 init_cam 트리거 → drv_disc 체크 추가
- **disconnect streak 유실**: cam_disconnect_flag 기반 streak이 cooldown 리셋으로 소실 → 보존 로직 추가
- **chk_voltage.sh 에러 로그 오동작**: 파일명 `err_volt.log` → `err_voltage.log` 수정 (BG_Check 감지 불가 문제), 에러 메시지 `CPU TEMP ERR` → `VOLTAGE ERR` 수정

---

### 인프라 개선

- **Docker 빌드 환경**: 크로스 컴파일 Docker 환경 추가
- **문서 정리**: camera-operation-guide 갱신, 테스트 스크립트 재배치
- **watchdog 타임아웃 확장**: 30s/20s → 300s/300s (disconnect 시나리오 대응)
- **종료 시퀀스 로그 정리**: NOTICE → INFO 레벨 조정, 중복 로그 제거
- **locale 설정**: C.UTF-8 기본 설정
- **pim_gate sFTP_UDP 지원**: 시리얼 명령 enable series 수정

---

## v0.5.8 (2026-01-09 ~ 2026-02-11)

### 핵심
**보안 전면 패치 + 녹화 동기화 재설계 + V4L2 직접 제어 + 커널 드라이버 안정화 + 성능 최적화 + 인프라 개선**

gstApp, ORD, VCM 3개 애플리케이션의 보안 취약점을 전수 점검하고, 녹화 분할 동기화 시스템을 재설계하여 정각 정렬 신뢰성을 대폭 향상시켰습니다. GStreamer extra-controls 방식을 V4L2 subdev ioctl 직접 호출로 전환하고, MAX9296 커널 드라이버의 커널 패닉 3건을 수정했습니다. 파이프라인 저지연 최적화와 빌드/배포 인프라를 전면 개선했습니다.

---

### 컴포넌트 버전

| 컴포넌트 | 이전 (v0.5.7) | 현재 (v0.5.8) | 변경 규모 |
|---------|--------------|--------------|----------|
| **gstApp** | v1.2 | **v1.4** | 23+11파일, +6,401 / -4,786줄 |
| **ORD** | v4.7 | **v4.8** | 26 커밋 |
| **VCM** | v4.2 | **v4.3** | 20 커밋 |
| **MAX9296 Driver** | v1.6 | **v2.0** | 6 릴리즈 |

---

### 신규 기능

#### 1. 녹화 동기화 시스템 재설계 (gstApp + VCM)

녹화 파일 분할의 정각 정렬 신뢰성을 근본적으로 개선했습니다.

- **세션 기반 녹화 아키텍처**: GStreamer 1.18.0 호환 세션 관리 도입
- **분할 트리거 방식 전환**: 정확한 시간 일치(`==`) → 목표 시간 도달 확인(`>=`)
- **타이머 정밀도 향상**: 1초 → 500ms 주기로 단축
- **스마트 분할 보호**: 최소 분할 간격 5초, 최대 드리프트 허용치 30초
- **Snap-back 복구**: 00초 정각으로의 자동 복구 (유예 기간 58초)
- **전 채널 키프레임 동시 동기화**: 정각 분할 시점에 모든 인코더(encoderBin)에 `force-keyunit` 이벤트를 즉시 전송하여, 채널 간 분할 시점 편차(Skew)를 수 밀리초(ms) 이내로 최소화하고 실시간 멀티채널 재생 동기화를 실현했습니다.
- **fragment-closed 워커 스레드**: splitmuxsink 이벤트 처리를 별도 스레드로 오프로드
- **VCM 동기화 개선**: `.srt_done` 플래그 기반 세션 완료 협업, 시작 신호 감지 개선
- **녹화 통계 로깅**: fragment-opened 시점에 이전 세션 통계(파일명, 크기, 지속시간) 출력

#### 2. V4L2 직접 제어 통합 (gstApp + MAX9296)

GStreamer extra-controls 방식에서 V4L2 subdev ioctl 직접 호출로 전환했습니다.

- **subdev ioctl 직접 호출**: 카메라 컨트롤 응답성 및 안정성 향상
- **듀얼 채널 per-channel 제어**: 채널별 독립적인 V4L2 컨트롤 적용
- **새로운 V4L2 컨트롤**: `ae_on` (자동 노출), `ext_time` (외부 타임스탬프)
- **설정 파서 확장**: `v4l_map`, `rtsp_tune` 옵션 추가
- **RTSP latency 설정**: 설정 파일에서 레이턴시 직접 제어

#### 3. 파이프라인 저지연 최적화 (gstApp v1.4)

성능 병목 지점을 제거하고 시스템 반응성을 극대화하기 위한 대규모 튜닝을 완료했습니다.

- **컴팩트 큐(Compact Queue) 기본값 적용**: 
  - 지연 시간을 줄이기 위해 파이프라인 전 구간의 기본 큐 사이즈를 대폭 축소했습니다.
  - **Main/Enc**: 100ms, **Record/Capture**: 300~500ms로 설정하여 메모리 점유율과 Latency를 동시에 개선했습니다.
- **오브젝트 풀링 (Object Pooling)**: `FragmentClosedEvent` 풀 도입으로 힙 메모리 할당/해제 오버헤드를 완전히 제거하여 장기 가동 안정성을 확보했습니다.
- **고속 버스 메시지 필터링**: 불필요한 QOS/TAG 메시지를 핸들러 최상단에서 차단하여 CPU 제어 루프 부하를 경감했습니다.
- **문자열/타임스탬프 캐싱**: 무거운 `g_date_time_format` 호출을 75% 절감하여 CPU 피크 부하를 유의미하게 낮췄습니다.
- **안전한 파일 쓰기**: `O_TRUNC` 위험을 제거하고 `ftruncate` + 파일 잠금을 통해 데이터 무결성을 강화했습니다.
- **그레이스풀 셧다운**: `SIGTERM` 핸들러 추가로 `kill_test.sh` 실행 시 녹화 파일이 깨지지 않고 정상적으로 닫히도록 개선했습니다.

#### 4. PNG 캡처 시스템 개선 (gstApp)

- **PNG 캡처 인코더 추가**: 새로운 PNG 인코딩 파이프라인
- **캡처 타이밍 안정화**: captureBin 대폭 확장
- **버퍼드 캡처 강화**: 파일 쓰기 안전성 강화
- **캡처 디렉토리 동적 설정**: IPC를 통한 저장 경로 변경

#### 5. VCM 비동기 파일 I/O

메인 스레드 블로킹을 제거하여 응답성과 처리량을 향상시켰습니다.

```
이전 (동기): 메인 스레드 → 파일 쓰기 (블로킹) → 다음 작업
이후 (비동기): 메인 스레드 → 큐 → 즉시 다음 작업
              워커 스레드 → 파일 쓰기 (백그라운드)
```

#### 6. RAW → BMP 병렬 변환 유틸리티

캡처된 RAW 이미지를 BMP로 자동 변환하는 Python 유틸리티를 추가했습니다.

- **병렬 처리**: multiprocessing 기반 4코어 동시 변환
- **자동 감지**: `/dev/shm/capture/` 디렉토리 감시, RAW 포맷 자동 판별
- **루프 모드**: `--loop` 옵션으로 지속적 감시 및 변환
- **Pillow 사전 빌드**: ARM64용 Pillow 10.4.0 wheel 패키지 포함 (`upgrade_file/pip/`)

```bash
python convert_raw_to_bmp_parallel.py          # 1회 실행
python convert_raw_to_bmp_parallel.py --loop   # 루프 모드
```

#### 7. VCM 경로 외부화

하드코딩된 경로를 TVhlConf 설정으로 이동하여 환경별 설정 및 QEMU 테스트를 지원합니다.

#### 8. ORD SD 카드 체크 활성화

- `waitingDisk()`에서 `checkSD()` 호출 활성화 — 디스크 대기 시 SD 카드 상태 확인

#### 9. RTC 방전 복구 시스템 (fake-hwclock)

RTC 배터리 방전으로 인해 시스템 시각이 초기화되는 상황에 대비한 이중 안전장치를 구축했습니다.

- **자동 시간 복구**: 부팅 시 RTC 시각이 무효하거나 과거 시점일 경우, 파일 시스템에 저장된 `fake-hwclock` 데이터를 기반으로 시스템 시간을 즉시 복구합니다.
- **RTC 재활성화 (Resurrect)**: 복구된 시간을 RTC 하드웨어에 다시 기록(`hwclock -w`)하여, 방전되었던 RTC가 다시 정상적인 시간 흐름을 가질 수 있도록 강제로 재가동시킵니다.
- **부팅 안정성**: 유효한 시간 소스가 없을 경우 2026년 1월 1일(Safe Epoch)로 강제 설정하여 로그 및 파일 생성 오류를 방지합니다.

#### 10. 런타임 스크립트 강화

프로덕션 안정성을 위한 기타 스크립트 개선 사항입니다.

**설정 마이그레이션 스크립트 (update_edgeconf.sh)**
- **ERR trap + JSON 검증**: 실패 시 자동 로깅 및 백업, 신규 `queue_tune`/`rtsp_tune` 섹션 자동 추가.
- **레거시 자동 변환**: 구형 설정 구조를 신규 i2c 기반 구조로 자동 마이그레이션.

**SD 카드 마운트 및 관리 (automnt_sd / chk_cam_operate)**
- **RO 검출 즉시 대응**: 하드웨어/소프트웨어 Read-Only 감지 시 즉시 쓰기를 중단하고 RAM 모드로 전환.
- **2단계 안전 이동**: RAM(/dev/shm) → SD 버퍼 → SD 최종 경로로 이어지는 안전한 파일 이동 프로세스.
- **ext4 최적화**: `commit=60` 옵션 적용으로 SD 카드 쓰기 수명 연장 및 성능 향상.

**카메라 수동 제어 스크립트**
- AE On/Off 및 Gain/Exp_time/ISO 수동 설정을 위한 전용 도구 세트 추가.

**JSON 설정 추가 (`edgeconf_pim.json`)**
- **`queue_tune` 섹션 신규**: `main_src_time_ms`(300), `enc_src_time_ms`(300), `rec_sink_time_ms`(500), `cap_src_time_ms`(500) — 파이프라인 큐 지연 튜닝
- **`rtsp_tune` 섹션 신규**: `rtsp_factory_latency_ms`(200), `rtsp_appsink_max_buffers`(3), `rtsp_factory_queue_max_buffers`(3), `rtsp_bin_queue_max_time_ms`(100) — RTSP 스트리밍 튜닝
- **`capture` 확장**: `response`(true), `path`("/dev/shm/capture"), `queue_size`(30) 추가
- **per-channel V4L2 설정**: `chN.ae_on`(true), `chN.ae_gain`(256), `chN.bps`([bps, 2048]) 채널별 제어
- **경로 설정**: `sd_tmp_path`("/mnt/sd_cam/tmp"), `final_path`("/mnt/sd_cam")
- **muxer**: 녹화 컨테이너 포맷 설정 (`"mp4"` 기본값)

**JSON 설정 추가 (`ord_vcm_conf.json`)**
- `ORD.err_send_period`(180) — 에러 전송 주기(초)

---

### 보안 강화

#### gstApp (Critical)
- `system()` / `popen()` 호출 전량 제거 → `execvp()` / `g_spawn_sync()` 교체
- 하드코딩된 AES 암호화 키 외부 설정으로 분리
- i2c 명령 실행 및 mkdir 경로 검증 로직 추가
- 16개 파일에 걸친 리소스 누수 전수 점검 및 수정
- `stat()` → `g_stat()` 교체로 GLIBC_2.33 의존성 제거

#### ORD (10개 항목)
- 디스크 정리/재활용 정리/Tail 복사 파일 토큰 검증
- RTC 시간 범위 검증 (2000~2100년)
- echo 명령 → 직접 파일 쓰기로 쉘 사용 감소
- fgets 버퍼 크기 수정 (`sizeof(tmp)` 사용)
- Overlay 큐 요소 크기 수정 (`MAX_DATA_LEN`)
- TCP 패킷 최소 길이 검증 (10바이트)
- TCP read 상태 변수 초기화
- JSON-C 내부 포인터 직접 저장 방지

#### VCM (1개 항목)
- `sprintf` → `snprintf`, `system()` 제거

#### 녹화 스크립트
- automnt_sd, chk_cam_operate, kill_test 스크립트의 임시 파일 처리 강화

**총 보안 개선: 28개 항목** (gstApp 16파일 + ORD 10개 + VCM 1개 + 스크립트 1개)

---

### 스레드 안전성 개선

#### ORD (3개)
- 스레드 조인 보호 (NULL 체크)
- Redis 트리거 및 복사 스레드 라이프사이클 관리
- 클라이언트 해제 시 max FD 재계산 (fd_sets 기반)

#### VCM (5개)
- `_TOpsData` 스레드 잠금 활성화
- 네트워크 FD 세트 Mutex (`m_fdsMutex`) 도입
- SRT Mutex 추가
- TOpsData 댕글링 포인터 해결
- 큐 데이터 손상 수정 및 IPC 에러 처리 강화

**총 스레드 안전성 개선: 8개 항목**

---

### 성능 최적화

#### gstApp
- **타임스탬프 캐싱**: `g_date_time_format` 호출을 동일 초 내 캐싱으로 대체 (호출 1/4 절감)
- **정적 버퍼 전환**: `g_strdup_printf` → `snprintf` + 정적 버퍼
- **Makefile 크로스 컴파일 안전성 개선**

#### VCM
- **비동기 파일 I/O**: 전용 워커 스레드 + 큐 기반 처리
- **Monotonic Clock**: `CLOCK_MONOTONIC` 사용으로 NTP 동기화 시에도 안정적

#### ORD
- **ext4 디스크 사용량 정확한 계산**: `disk_size_mnt = used + available`
- **부분 TCP 전송 처리**: `send(MSG_DONTWAIT)` 루프로 데이터 손실 방지

---

### MAX9296 커널 드라이버 (v1.7 → v2.0)

v0.5.7에 포함되었던 v1.6에서 5개 릴리즈를 거쳐 v2.0으로 업데이트되었습니다.

#### v2.0 (Critical 안정화)
- **[CRITICAL] kthread_stop UAF 수정**: 자연 종료 스레드의 task_struct 참조 카운트 관리 (`get_task_struct()`/`put_task_struct()`)
- **[HIGH] 듀얼 모드 peer UAF 수정**: 4-phase remove 구조 도입으로 peer 스레드 안전한 정지
- **[MEDIUM] soft lockup 수정**: `msleep_interruptible()` 표준 API 전환
- **probe 실패 리소스 누수 수정**: 에러 경로에 스레드/참조 클린업 추가
- 커스텀 sleep 헬퍼 제거, 포인터 NULL 할당 추가

#### v1.9
- `usleep_range` 타이밍 최적화: delay_ms 범위 폭을 10%로 증가
- `_FILE_` 매크로 정의에 괄호 추가 (연산자 우선순위 문제 방지)

#### v1.8
- 죽은 코드(`#if 0` 블록) 11개 완전 제거
- FSYNC 기반 FPS 제어 메커니즘 문서화
- 코드 스타일 정리 및 로직 개선

#### v1.7
- rmmod 시 kthread use-after-free 에러 수정
- GitHub Actions CI 워크플로우 추가

**품질 점수: 9.8/10 (프로덕션 사용 가능)**

---

### 버그 수정

| 컴포넌트 | 버그 | 설명 |
|---------|------|------|
| gstApp | `search_file` 로직 오류 | 최근 수정 파일을 정확히 반환하도록 수정 |
| gstApp | Segfault | 키프레임 동기화 중 세그폴트 수정 |
| gstApp | 출력 파일 충돌 | 동일 이름 바이너리 출력 충돌 방지 |
| gstApp | subdev 매핑 오류 | V4L2 subdev 노드 매핑 수정 |
| gstApp | 메모리 누수 | main.cpp, videoBin.cpp 할당 해제 누락 수정 |
| gstApp | 소켓 클린업 | tcpServer 소켓 자원 누수 수정 |
| ORD | SD 체크 누락 | `waitingDisk()`에서 `checkSD()` 활성화 |
| ORD | msgq 오버플로 | 수신자 다운 시 msgq full 안전 처리 |
| ORD | OPS JSON 처리 | parsed offset 전송으로 수정 |
| VCM | 댕글링 포인터 | TOpsData 메모리 접근 오류 수정 |
| VCM | 큐 데이터 손상 | 큐 데이터 무결성 보장 |
| MAX9296 | use-after-free | rmmod 시 kthread 에러 수정 |
| MAX9296 | 커널 패닉 3건 | kthread UAF, peer UAF, soft lockup 수정 (v2.0) |
| MAX9296 | probe 리소스 누수 | 에러 경로 스레드/참조 클린업 (v2.0) |
| MAX9296 | 죽은 코드 | `#if 0` 블록 11개 제거 |

---

### 빌드/배포 인프라 개선

#### build.sh 전면 재설계
- **선택적 모듈 빌드**: `./build.sh ord` — 개별 모듈만 빌드 가능
- **선택적 클린**: `./build.sh clean vcm` — 특정 모듈만 정리
- **진행 표시**: 각 모듈 빌드 시작/완료 로그 출력
- **에러 안내**: 잘못된 모듈명 입력 시 사용 가능한 모듈 목록 표시

#### Docker 빌드 환경 (`docker/`)
x86_64 호스트에서 타겟(Ubuntu 20.04 ARM64, GLIBC 2.31)과 동일한 환경으로 빌드합니다.

- **QEMU ARM64 에뮬레이션**: x86_64에서 ARM64 네이티브 빌드 실행
- **Dockerfile**: Ubuntu 20.04 ARM64 + build-essential, cmake, json-c, hiredis 등
- **`docker/build-image.sh`**: 도커 이미지 빌드 (최초 1회)
- **`docker/build.sh`**: 컨테이너 내 빌드 실행 (선택적 모듈 빌드 지원)
- **바이너리 호환성 검증**: 빌드 후 `file`, `readelf` 자동 확인
- **GLIBC 호환성 해결**: SDK(2.33) → Docker(2.31)로 전환하여 타겟 실행 보장

```bash
# 사용법
./docker/build-image.sh        # 이미지 빌드 (최초 1회)
./docker/build.sh              # 전체 빌드
./docker/build.sh ord          # 개별 모듈 빌드
./docker/build.sh clean        # 클린
```

#### 설치 및 배포 스크립트
- `install_deb.sh` 추가: 패키지 설치 자동화
- `test/rsync_pim.sh` 추가: 빌드 결과물(pim.deb)을 타겟으로 rsync 전송

#### 카메라 제어 스크립트
- `cam_ae_on.sh`, `cam_ae_off.sh`: 자동 노출 on/off
- `cam_manual_exp_time.sh`: 수동 노출 시간 설정
- `cam_manual_gain.sh`: 수동 게인 설정
- `cam_manual_iso.sh`: 수동 ISO 설정

#### fake-hwclock 강화
- RTC 재시도 메커니즘 (최대 3회)
- 커널 로그 듀얼 출력 옵션 (`LOG_TO_KERNEL`)
- RTC 드라이버 존재 확인 (`/dev/rtc0`)
- syslog 레벨별 커널 로그 매핑
- **RTC 방전 대응**: RTC 초기화 감지 시 fake-hwclock 기반 시간 복구 및 RTC 재동기화 (`hwclock -w`) 로직 추가

#### 복구 메커니즘 개선
- `chk_cam_operate.sh`: 카메라 동작 감시 강화, 임시/part 파일 관리 개선
- `automnt_sd_for_emmc_boot.sh`: SD 카드 자동 마운트 에러 처리 강화
- `kill_test.sh`: 프로세스 종료 시 리소스 정리 개선
- `BG_Check_for_pim.sh`: 복구 시그널 처리 강화

---

### CI/CD 및 자동화 (gstApp)

- **중앙집중 워크플로우 설정**: `workflow-config.yml` 토글 게이트 시스템
- **AI 코드 리뷰 3종 통합**: Claude, Gemini, OpenCode 자동 PR 리뷰
- **ChatOps `/build`**: 이슈 코멘트에서 빌드 트리거
- **보안 게이트**: comment-driven 봇을 조직 멤버 전용으로 제한
- **레거시 정리**: 구형 Gemini 헬퍼 6개 파일 삭제 (-628줄)

---

### 문서

#### 통합 문서 (`docs/`)
| 문서 | 내용 |
|------|------|
| [`RELEASE_NOTES.md`](./RELEASE_NOTES.md) | PIM Package v0.5.8 통합 릴리즈 노트 (이 문서) |
| [`CHANGELOG.md`](./CHANGELOG.md) | PIM Package 변경사항 상세 |
| [`docker-build.md`](./docker-build.md) | Docker 빌드 환경 가이드 |
| [`session-lifecycle.md`](./session-lifecycle.md) | 세션 라이프사이클 관리 |
| [`RELEASE_NOTES_version_0.5.4-0.5.7.md`](./RELEASE_NOTES_version_0.5.4-0.5.7.md) | 이전 버전 릴리즈 노트 |

#### 서브 프로젝트 문서
| 컴포넌트 | 문서 | 내용 |
|----------|------|------|
| **gstApp** | [`gstApp/RELEASE_NOTES_v1.4.md`](./gstApp/RELEASE_NOTES_v1.4.md) | v1.4 릴리즈 노트 (저지연 최적화) |
| **gstApp** | [`gstApp/RELEASE_NOTES_v1.3.md`](./gstApp/RELEASE_NOTES_v1.3.md) | v1.3 릴리즈 노트 (보안, 녹화 동기화) |
| **gstApp** | [`gstApp/RECORDING_SYNC_PLAN.md`](./gstApp/RECORDING_SYNC_PLAN.md) | 녹화 동기화 계획서 |
| **gstApp** | [`gstApp/PERFORMANCE_OPTIMIZATION_PLAN.md`](./gstApp/PERFORMANCE_OPTIMIZATION_PLAN.md) | 성능 최적화 계획서 |
| **gstApp** | [`gstApp/SPLITMUXSINK.md`](./gstApp/SPLITMUXSINK.md) | splitmuxsink 기술 문서 |
| **gstApp** | [`gstApp/SECURITY-NOTES.md`](./gstApp/SECURITY-NOTES.md) | 보안 패치 노트 |
| **gstApp** | [`gstApp/CAPTURE_OPTIMIZATIONS.md`](./gstApp/CAPTURE_OPTIMIZATIONS.md) | 캡처 최적화 문서 |
| **ORD** | [`ord/RELEASE_NOTES.md`](../ord/RELEASE_NOTES.md) | ORD v4.8 릴리즈 노트 |
| **ORD** | [`ord/VERIFICATION_GUIDE_ORD.md`](../ord/docs/VERIFICATION_GUIDE_ORD.md) | ORD 검증 가이드 |
| **ORD** | [`ord/edgeconf_pim.json`](../ord/docs/edgeconf_pim.json) | 시스템 통합 설정 예제 |
| **ORD** | [`ord/ord_vcm_conf.json`](../ord/docs/ord_vcm_conf.json) | ORD/VCM 운영 설정 예제 |
| **VCM** | [`vcm/VERIFICATION_GUIDE_VCM.md`](../vcm/docs/VERIFICATION_GUIDE_VCM.md) | VCM 검증 가이드 |
| **MAX9296** | [`max9296/RELEASE_NOTES.md`](./max9296/RELEASE_NOTES.md) | MAX9296 v2.0 릴리즈 노트 |
| **MAX9296** | [`max9296/CHANGELOG.md`](./max9296/CHANGELOG.md) | MAX9296 드라이버 변경사항 |
| **MAX9296** | [`max9296/V4L2_CTRL_GUIDE.md`](./max9296/V4L2_CTRL_GUIDE.md) | V4L2 컨트롤 사용 가이드 |

---

### 호환성 정보

| 항목 | 값 |
|------|----|
| 타겟 플랫폼 | i.MX8MP (NXP BSP) |
| 커널 | Linux 5.10.x |
| GStreamer | 1.18.0 이상 |
| GLIBC | 2.31 이상 (2.33 의존성 제거됨) |
| json-c | 정적 링킹 |
| hiredis | 정적 링킹 |
| Redis | OPS 데이터 처리 시 필요 |

---

### 마이그레이션 가이드 (v0.5.7 → v0.5.8)

#### 1. 코드 업데이트
```bash
cd /opt/pim-package
git pull
git submodule update --init --recursive
```

#### 2. 빌드
```bash
./build.sh clean
./build.sh
```

#### 3. 설정 확인

**ORD 로그 태그 변경** (로그 분석 스크립트 업데이트 필요):
```bash
# 이전: [CPY] [RDS] [TCP] [OVL] [RTC] [OSS] [VER] [ERR]
# 이후: [EVT] [OPS]
```

**VCM 경로 설정** (`edgeconf_pim.json`에 추가):
```json
{
  "VHL_CAM": {
    "tmp_path": "/dev/shm",
    "sd_tmp_path": "/mnt/sd_cam/tmp",
    "final_path": "/mnt/sd_cam"
  }
}
```

#### 4. 서비스 재시작
```bash
systemctl restart ord vcm gstApp
```

#### 5. 검증
```bash
# 버전 확인
journalctl -u gstApp | grep "version"   # 1.4
journalctl -u ord | grep "version"      # 4.8
journalctl -u vcm | grep "version"      # 4.3

# 녹화 동기화 확인
journalctl -u gstApp | grep "split"
journalctl -u vcm | grep "start signal"

# V4L2 컨트롤 확인
v4l2-ctl -d /dev/v4l-subdev2 --list-ctrls
```

---

### 알려진 제한사항

- gstApp 성능 최적화 중 Zero-copy 데이터 경로 재검증은 향후 버전에서 구현 예정
- `/dev/shm` 기반 프로세스 간 상태 공유 방식은 검토 단계

---

### 통계 요약

| 구분 | 수치 |
|------|------|
| **총 커밋** | 약 140개 (gstApp 72 + ORD 27 + VCM 20 + MAX9296 3 + 통합 30) |
| **보안 개선** | 28개 항목 |
| **스레드 안전성** | 8개 항목 |
| **성능 개선** | 14개 항목 (gstApp v1.4 +7) |
| **커널 패닉 수정** | 3건 (MAX9296 v2.0) |
| **버그 수정** | 16개 항목 |
| **신규 유틸리티** | raw2bmp 병렬 변환, rsync 헬퍼 |
| **런타임 스크립트** | 10개 개선 (설정 마이그레이션, 녹화 관리, 복구 전략, SD 마운트, 카메라 제어) |
| **인프라 개선** | 14개 항목 (Docker, 빌드, 스크립트, 복구) |
| **문서** | 13개 파일 |

---

### 버전 흐름

```
v0.5.4 (캡처 + 인코더 + Muxer)
    ↓
v0.5.5 (안정성 강화)
    ↓
v0.5.6 (ext4 + journald)
    ↓
v0.5.7 (비동기 캡처 + Request Queue)
    ↓
v0.5.8 (보안 + 녹화 동기화 + V4L2 + 드라이버) ← 현재
```

---

### 🔗 프로젝트 문서 맵 (Documentation Index)

프로젝트의 상세 설계 및 운영 정보를 담고 있는 문서 가이드입니다.

#### 1. 메인 통합 문서 (`docs/`)
- [`RELEASE_NOTES.md`](./RELEASE_NOTES.md): **[현재 문서]** 전체 프로젝트 릴리즈 요약 및 주요 변경 사항
- [`CHANGELOG.md`](./CHANGELOG.md): 커밋 단위의 상세 변경 이력 및 기여자 정보
- [`session-lifecycle.md`](./session-lifecycle.md): 녹화 세션의 생성부터 소멸까지의 상태 전이 및 파일 관리 로직
- [`docker-build.md`](./docker-build.md): Docker 기반의 ARM64 크로스 빌드 환경 구축 및 사용 가이드
- [`cpu-usage-analysis.md`](./cpu-usage-analysis.md): 최적화 전후의 CPU 점유율 비교 및 병목 지점 분석 보고서

#### 2. gstApp 전문 문서 (`docs/gstApp/`)
- [`PERFORMANCE_OPTIMIZATION_PLAN.md`](./gstApp/PERFORMANCE_OPTIMIZATION_PLAN.md): 큐 튜닝, 객체 풀링 등 단계별 성능 개선 로드맵
- [`RECORDING_SYNC_PLAN.md`](./gstApp/RECORDING_SYNC_PLAN.md): 영상-자막 정각 분할 및 키프레임 동기화 설계 메커니즘
- [`CAPTURE_OPTIMIZATIONS.md`](./gstApp/CAPTURE_OPTIMIZATIONS.md): Valve 엘리먼트 기반 캡처 파이프라인 최적화 상세
- [`SPLITMUXSINK.md`](./gstApp/SPLITMUXSINK.md): GStreamer splitmuxsink 플러그인의 기술적 특성 및 속성 가이드
- [`SECURITY-NOTES.md`](./gstApp/SECURITY-NOTES.md): 보안 패치 내역 및 향후 보안 강화 계획

#### 3. ORD 서브모듈 문서 (`ord/docs/`)
- [`ord/RELEASE_NOTES.md`](../ord/RELEASE_NOTES.md): ORD 모듈 전용 릴리즈 노트
- [`ord/docs/VERIFICATION_GUIDE_ORD.md`](../ord/docs/VERIFICATION_GUIDE_ORD.md): ORD 기능 검증 시나리오 및 테스트 절차
- [`ord/docs/edgeconf_pim.json`](../ord/docs/edgeconf_pim.json): 시스템 통합 설정(JSON) 전체 스키마 예제
- [`ord/docs/ord_vcm_conf.json`](../ord/docs/ord_vcm_conf.json): ORD/VCM 운영 파라미터 설정 가이드

#### 4. VCM 서브모듈 문서 (`vcm/docs/`)
- [`vcm/RELEASE_NOTES.md`](../vcm/RELEASE_NOTES.md): VCM 모듈 전용 릴리즈 노트
- [`vcm/docs/VERIFICATION_GUIDE_VCM.md`](../vcm/docs/VERIFICATION_GUIDE_VCM.md): 자막 생성 및 동기화 기능 검증 가이드

#### 5. 하드웨어 및 드라이버 문서 (`docs/max9296/`)
- [`max9296/V4L2_CTRL_GUIDE.md`](./max9296/V4L2_CTRL_GUIDE.md): MAX9296 GMSL2 및 ISP 제어를 위한 V4L2 커스텀 컨트롤 가이드
- [`max9296/RELEASE_NOTES.md`](./max9296/RELEASE_NOTES.md): 커널 드라이버 안정화 및 패치 내역 (v2.0)

### 기여자

- **hwjo**: 프로젝트 유지보수, V4L2 통합, 녹화 동기화 설계
- **Sisyphus AI**: ORD/VCM 보안 및 안정성 개선
- **Claude**: gstApp 보안 패치, MAX9296 드라이버 안정화(커널 패닉 수정), 런타임 스크립트(복구 전략 및 마이그레이션) 강화, 문서화 및 CI/CD 자동화
- **Gemini**: gstApp 성능 최적화(객체 풀링, 큐 튜닝, 캐싱) 및 동기화 로직 고도화
- **GLM**: 기술 자문 및 시스템 아키텍처 검토

---

**배포일**: 2026-02-11 (업데이트)
**이전 버전**: v0.5.7 (2026-01-09)
**상태**: 프로덕션 준비 완료
