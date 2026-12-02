#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Guest side (Alpine, root): boot Android once on a blank /data (the disk
# labelled "data") and shut it down cleanly, so that disk can ship as a
# pre-booted /data: a first boot (package setup, code verification, the
# launcher's first start) takes ~10 minutes in Node and much longer in a
# browser; later boots reuse what it wrote.
#   android-preboot.sh [max seconds to boot_completed, 1800] [settle seconds, 120]
MAX=${1:-1800}
SETTLE=${2:-120}
/mnt/host/android-init.sh $((MAX + SETTLE + 600)) > /tmp/init-report.txt 2>&1 &
REPORT=$!
# Android's init, once android-init.sh started it
ipid() { ps -o pid,args | awk '$2 == "/system/bin/init" && $3 == "second_stage" {print $1; exit}'; }
i=0
while [ $i -lt 120 ] && [ -z "$(ipid)" ]; do sleep 2; i=$((i + 2)); done
IPID=$(ipid)
[ -n "$IPID" ] || { echo "preboot: Android's init did not start"; exit 1; }
CH="nsenter -t $IPID -m -p -u -r -w"
prop() { $CH /system/bin/getprop "$1" 2>/dev/null; }
t=0
while [ $t -lt $MAX ] && [ "$(prop sys.boot_completed)" != 1 ]; do sleep 10; t=$((t + 10)); done
if [ "$(prop sys.boot_completed)" != 1 ]; then
	echo "preboot: no boot_completed after ${MAX}s"
	exit 1
fi
echo "preboot: boot_completed after ~${t}s; settling ${SETTLE}s (BOOT_COMPLETED receivers, the launcher)"
sleep $SETTLE
echo "preboot: home activity: $($CH /system/bin/dumpsys activity activities 2>/dev/null | grep -m1 -E 'mResumedActivity|topResumedActivity' | sed 's/^ *//')"
# Leave out what belongs to this boot only
$CH /system/bin/sh -c 'rm -rf /data/tombstones/* /data/system/dropbox/* /data/anr/* /data/.unkernel-boots' 2>/dev/null
# A clean shutdown: init stops the services, syncs and unmounts what it
# mounted, then reboot() ends its PID namespace
$CH /system/bin/setprop sys.powerctl shutdown
i=0
while [ $i -lt 180 ] && kill -0 $IPID 2>/dev/null; do sleep 2; i=$((i + 2)); done
kill -0 $IPID 2>/dev/null && echo "preboot: init still running after ${i}s" || echo "preboot: Android shut down after ${i}s"
kill $REPORT 2>/dev/null
sync
umount /android/data 2>/dev/null && echo "preboot: /data unmounted" || echo "preboot: /data still mounted: $(grep ' /android/data ' /proc/mounts)"
df -h /dev/wdd 2>/dev/null | tail -1
