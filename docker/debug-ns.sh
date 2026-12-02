#!/bin/sh
# Guest: after android-init.sh, probe from inside init's mount namespace.
IPID=$(ps -o pid,args | awk '$2 == "/system/bin/init" && $3 == "second_stage" {print $1; exit}')
echo "init pid $IPID"
nsenter -t $IPID -m -p -r -w /system/bin/toybox ls /apex | head -5
nsenter -t $IPID -m -p -r -w /system/bin/getprop ro.build.version.sdk; echo "getprop rc=$?"
