#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Derive vendor.img (Android's vendor partition for unkernel) from Waydroid's
# LineageOS 20 (Android 13) MAINLINE vendor image: open source and freely
# redistributable, unlike the emulator and GSI images used before. It already
# has what Android needs here: Mesa (EGL/GLES on virgl or llvmpipe), minigbm
# gralloc (allocator and mapper 4.0 on Mesa's GBM), software HALs, the
# composer service (HIDL 2.1, passthrough) and a vendor SELinux policy.
# Changes, in the ext4 image with debugfs (labels kept or set):
# - our composer module (hwcomposer.unkernel: client composition shown on
#   /dev/dri/card0 with KMS) instead of Waydroid's (Wayland on the host)
# - Waydroid's host-side HALs (display, window, task, clipboard: served by
#   the Waydroid daemon over binder) out of the manifest
# - build.prop: 64-bit only, the props Waydroid's host tool normally writes
#   to waydroid.prop, and unkernel's (memfd, unencrypted /data, timeouts)
# - unkernel.rc: /data is mounted before init; the allocator starts once the
#   composer holds DRM master
# Runs in the undroid-kernel-build container:
#   HWC=hwcomposer.unkernel.so [SYSTEM_IMG=system.img] waydroid-vendor.sh waydroid-vendor.img vendor.img
# Then android-strip32.sh vendor.img to drop /lib (32-bit Mesa) and ELF32 HALs.
set -euo pipefail
src=$1 out=$2
tmp=$(mktemp -d)
cp "$src" "$out"
# Waydroid's image is full: room for the composer and edits
e2fsck -fy "$out" >/dev/null 2>&1 || true
resize2fs "$out" 448M >/dev/null 2>&1

# replace FILE (path in the image) with the local file $tmp/new, same label
replace() {
	local path=$1
	debugfs -R "ea_get -V $path security.selinux" "$src" 2>/dev/null | head -c -1 > $tmp/label
	debugfs -w -f - "$out" >/dev/null 2>&1 <<-EOF
	rm $path
	write $tmp/new $path
	ea_set -f $tmp/label $path security.selinux
	sif $path mode 0100644
	EOF
	echo "replaced $path ($(tr -d '\0' < $tmp/label))"
}

# add FILE (path in the image) from $tmp/new, labelled $2, mode $3 (0644)
add() {
	printf '%s\0' "$2" > $tmp/label
	debugfs -w -f - "$out" >/dev/null 2>&1 <<-EOF
	rm $1
	write $tmp/new $1
	ea_set -f $tmp/label $1 security.selinux
	sif $1 mode 0100${3:-644}
	EOF
	echo "added $1 ($2)"
}

# build.prop
debugfs -R "cat /build.prop" "$out" 2>/dev/null > $tmp/new
# kwemu runs AArch64 only: a 64-bit ABI list (the zygote: android-init.sh
# binds a primary-only init.zygote64_32.rc; Waydroid ships no init.zygote64.rc)
sed -i 's/^ro.vendor.product.cpu.abilist=.*/ro.vendor.product.cpu.abilist=arm64-v8a/;
	s/^ro.vendor.product.cpu.abilist32=.*/ro.vendor.product.cpu.abilist32=/' $tmp/new
# Android warns that the device has "an internal problem" when the system
# and vendor fingerprints differ (Build.isBuildConsistent): Waydroid's system
# and vendor images are built on different days
if [ -n "${SYSTEM_IMG:-}" ]; then
	fp=$(debugfs -R "cat /system/build.prop" "$SYSTEM_IMG" 2>/dev/null | sed -n 's/^ro.system.build.fingerprint=//p')
	[ -n "$fp" ] && sed -i "s|^ro.vendor.build.fingerprint=.*|ro.vendor.build.fingerprint=$fp|" $tmp/new
fi
cat >> $tmp/new <<-EOF
# unkernel
# 64-bit only, explicitly (init derives the lists from the partitions
# otherwise; the system image lists armeabi-v7a)
ro.product.cpu.abilist=arm64-v8a
ro.product.cpu.abilist64=arm64-v8a
# what Waydroid's host tool writes to waydroid.prop for a GPU (MAINLINE)
ro.vndk.lite=true
ro.hardware.gralloc=minigbm_gbm_mesa
ro.hardware.egl=mesa
ro.opengles.version=196608
debug.stagefright.ccodec=0
waydroid.updater.disabled=true
# minigbm allocates on card0 (Mesa's GBM falls back to kms_swrast and dumb
# buffers there when the GPU has no 3D), the device the composer shows them on
gralloc.gbm.device=/dev/dri/card0
# the composer module: hwcomposer.unkernel (client composition on KMS)
ro.hardware.hwcomposer=unkernel
# audio: AOSP's stub primary module (Waydroid's plays through its host's
# PulseAudio)
ro.hardware.audio.primary=default
ro.sf.lcd_density=240
# no shader cache priming, boot animation or background blur: slow on an
# emulated CPU and software rendering
service.sf.prime_shader_cache=0
debug.sf.nobootanimation=1
ro.surface_flinger.supports_background_blur=0
ro.zygote.disable_gl_preload=1
# slow emulated hardware: the framework scales its watchdog and ANR
# timeouts by this (as Cuttlefish and the emulator do)
ro.hw_timeout_multiplier=10
# /data is set up before init: plain, so init.rc's zygote-start takes its
# unencrypted branch
ro.crypto.state=unencrypted
# no ashmem in mainline kernels: libcutils' ashmem on memfd (FMQs, ...)
sys.use_memfd=true
EOF
replace /build.prop

# The composer module
[ -n "${HWC:-}" ] && [ -f "$HWC" ] || { echo "HWC=hwcomposer.unkernel.so is required" >&2; exit 1; }
cp "$HWC" $tmp/new
add /lib64/hw/hwcomposer.unkernel.so u:object_r:vendor_file:s0
if [ -n "${WLANDR:-}" ] && [ -f "$WLANDR" ]; then
	cp "$WLANDR" $tmp/new
	add /bin/wlandr u:object_r:vendor_file:s0 755
fi

# kwemu runs AArch64 only: no 32-bit BoringSSL self-test (its failure
# reboots the device)
debugfs -R "cat /etc/init/boringssl_self_test.rc" "$out" 2>/dev/null | python3 -c '
import re, sys
s = sys.stdin.read()
s = re.sub(r"on early-init && property:ro.product.cpu.abilist32=\*\n\s*exec_start boringssl_self_test32_vendor\n", "", s)
s = re.sub(r"\nservice boringssl_self_test32_vendor .*?(?=\nservice |\Z)", "\n", s, flags=re.S)
sys.stdout.write(s)' > $tmp/new
grep -q self_test32 $tmp/new && { echo "boringssl_self_test.rc: 32-bit test still there" >&2; exit 1; }
replace /etc/init/boringssl_self_test.rc

# The audio HAL loads in audioserver (passthrough, below), in its sphal
# linker namespace, which sees /vendor/lib64, LL-NDK and VNDK-SP only: the
# VNDK libraries its implementations need besides, from the system's VNDK
# APEX (waydroid's own HAL process saw them through its vendor namespace).
[ -n "${SYSTEM_IMG:-}" ] || { echo "SYSTEM_IMG=system.img is required" >&2; exit 1; }
for lib in libfmq.so libmedia_helper.so libaudioutils.so libspeexresampler.so libtinyxml2.so; do
	debugfs -R "dump /system/apex/com.android.vndk.current/lib64/$lib $tmp/new" "$SYSTEM_IMG" 2>/dev/null
	[ -s $tmp/new ] || { echo "missing in the VNDK APEX: $lib" >&2; exit 1; }
	add /lib64/$lib u:object_r:vendor_file:s0 >/dev/null
done
echo "added the audio HAL's VNDK libraries to /lib64"

# HALs that are declared but do not run here: a client's getService()
# waits for a declared HAL (system_server for sensors). Waydroid's own
# (display, window, task, clipboard: its host daemon serves them), the
# 32-bit ones (CAS, OMX), the camera (no /dev/video*) and sensors
# (Waydroid's relays the host's and exits here). Audio's service is 32-bit
# too, but its implementations are 64-bit: audioserver loads them itself
# (passthrough), with AOSP's stub primary module (no sound).
debugfs -R "cat /etc/vintf/manifest.xml" "$out" 2>/dev/null | python3 -c '
import re, sys
gone = r"vendor\.waydroid\.[^<]*|android\.hardware\.(cas|media\.omx|camera\.provider|sensors)"
s = sys.stdin.read()
s = re.sub(r"\s*<hal format=\"hidl\">\s*<name>(" + gone + r")</name>.*?</hal>", "", s, flags=re.S)
# audio: in audioserver (passthrough), from the 64-bit implementations
s = re.sub(r"(<name>android\.hardware\.audio(\.effect)?</name>\s*<transport)>hwbinder<", lambda m: m.group(1) + " arch=" + chr(34) + "32+64" + chr(34) + ">passthrough<", s)
sys.stdout.write(s)' > $tmp/new
replace /etc/vintf/manifest.xml

{
	echo "# unkernel"
	echo
	echo "# no ashmem in mainline kernels: libcutils' ashmem on memfd (FMQs, ...);"
	echo "# init.rc sets sys.use_memfd false in post-fs-data"
	echo "on post-fs-data"
	echo "    setprop sys.use_memfd true"
	echo
	echo "# /data is mounted before init, so no mount_all --late reports it: say"
	echo "# what it would for an unencrypted /data (init.rc then starts the"
	echo "# main and late_start classes: installd, ...)"
	echo "on late-fs"
	echo "    trigger nonencrypted"
	echo
	echo "# The allocator opens card0 too: it starts once the composer holds DRM"
	echo "# master (hwcomposer.unkernel sets vendor.unkernel.hwc.ready)"
	echo "on early-init && property:ro.hardware.gralloc=minigbm_gbm_mesa"
	echo "    stop vendor.graphics.allocator-4-0"
	echo "on property:vendor.unkernel.hwc.ready=1"
	echo "    start vendor.graphics.allocator-4-0"
	echo
	echo "# Services that cannot run here: 32-bit binaries (kwemu runs AArch64"
	echo "# only: drmserver, mediaserver, the audio, CAS and OMX HALs) and the"
	echo "# camera (no /dev/video*), sensors and Waydroid's task HAL (their"
	echo "# relays to Waydroid's host). A stop before a service first starts disables"
	echo "# it (class_start skips it)."
	echo "on early-init"
	for svc in vendor.camera-provider-2-7-ext vendor.cas-hal-1-2 vendor.media.omx \
		drm media vendor.sensors-hal-1-0 task-hal-1-0; do
		echo "    stop $svc"
	done
} > $tmp/new
add /etc/init/unkernel.rc u:object_r:vendor_configs_file:s0

e2fsck -fn "$out" 2>&1 | tail -1
rm -rf "$tmp"
