#!/bin/sh
# Guest: why does ART fail to start? (strace of dalvikvm64 in the Android root)
apk add -q strace >/dev/null 2>&1 || echo "no strace"
/mnt/host/android-chroot.sh none
mkdir -p /android/data/system/environ
env -i PATH=/system/bin LD_LIBRARY_PATH=/apex/com.android.sdkext/lib64:/system/lib64 $(command -v chroot) /android /apex/com.android.sdkext/bin/derive_classpath /data/system/environ/classpath; echo "derive_classpath rc=$?"
cat /android/data/system/environ/classpath | cut -c1-400
echo "--- art javalib:"; ls /android/apex/com.android.art/javalib /android/apex/com.android.art/javalib/arm64 2>&1 | head -40
echo "--- system framework (boot image?):"; ls /android/system/framework | grep -E "^boot|arm64" ; ls /android/system/framework/arm64 2>&1 | head
cp /mnt/host/hello.dex /android/data/local/tmp/
cp $(command -v strace) /tmp/strace
ALD=/apex/com.android.art/lib64:/apex/com.android.i18n/lib64:/apex/com.android.runtime/lib64:/apex/com.android.os.statsd/lib64:/system/lib64
BCP=$(sed -n 's/^export BOOTCLASSPATH //p' /android/data/system/environ/classpath)
strace -f -o /tmp/art.trace -s 200 env -i ANDROID_ROOT=/system ANDROID_DATA=/data ANDROID_ART_ROOT=/apex/com.android.art \
  ANDROID_I18N_ROOT=/apex/com.android.i18n ANDROID_TZDATA_ROOT=/apex/com.android.tzdata BOOTCLASSPATH="$BCP" \
  LD_LIBRARY_PATH=$ALD $(command -v chroot) /android /apex/com.android.art/bin/dalvikvm64 -Xusejit:false -cp /data/local/tmp/hello.dex Hello
echo "rc=$?"
echo "--- failed opens/stats:"; grep -E "= -1 E" /tmp/art.trace | grep -vE "ld.config|EAGAIN" | grep -E "open|stat|access|exec|connect" | cut -c1-220 | tail -25
echo "--- writes:"; grep -E "write\(|writev\(" /tmp/art.trace | cut -c1-300 | tail -15
