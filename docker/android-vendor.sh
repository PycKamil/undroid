#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Derive vendor.img (Android's vendor partition for unkernel) from the AOSP
# Android 13 arm64 emulator image's vendor partition (emu-vendor.img): the
# same VNDK 33 as the GSI, software HALs (KeyMint, gatekeeper, health, ...),
# a device manifest and a vendor SELinux policy. With a Waydroid (LineageOS
# 20, also VNDK 33) vendor image as well, its graphics stack is added: Mesa
# (EGL/GLES with the virgl and llvmpipe drivers), LLVM, libdrm and the
# minigbm gralloc (allocator and mapper 4.0) on Mesa's GBM; the emulator's
# composer then runs in its client mode (surfaceflinger composes with GL, the
# composer shows the result on /dev/dri/card0 through KMS).
# Files are edited in the ext4 image with debugfs and keep or get SELinux
# labels. Runs in the undroid-kernel-build container:
#   [HWC=hwcomposer.unkernel.so] [SYSTEM_IMG=system.img] android-vendor.sh emu-vendor.img vendor.img [waydroid-vendor.img]
set -euo pipefail
src=$1 out=$2 gfx=${3:-}
tmp=$(mktemp -d)
cp "$src" "$out"
if [ -n "$gfx" ]; then
	# room for Mesa and LLVM
	e2fsck -fy "$out" >/dev/null 2>&1 || true
	resize2fs "$out" 640M >/dev/null 2>&1
fi

# replace FILE (path in the image) with the local file $tmp/new, same label
replace() {
	local path=$1
	# the label from the source image, raw (with its NUL)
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

# import PATH [LABEL [MODE] [DEST]]: copy a file from the graphics image
import() {
	local path=$1 label=${2:-u:object_r:same_process_hal_file:s0}
	debugfs -R "dump $path $tmp/new" "$gfx" 2>/dev/null
	[ -s $tmp/new ] || { echo "missing in $gfx: $path" >&2; exit 1; }
	add "${4:-$path}" "$label" "${3:-644}" >/dev/null
	echo "imported ${4:-$path} ($(stat -c %s $tmp/new) bytes, $label)"
}

# build.prop: kwemu runs AArch64 only, so a 64-bit zygote only; the GSI's
# flattened APEXes (no loop/dm-verity mounts of updatable ones).
debugfs -R "cat /build.prop" "$out" 2>/dev/null > $tmp/new
sed -i 's/^ro.zygote=.*/ro.zygote=zygote64/; s/^ro.apex.updatable=.*/ro.apex.updatable=false/' $tmp/new
# Android warns that the device has "an internal problem" when the system
# and vendor fingerprints differ (Build.isBuildConsistent): the vendor here
# is made for the GSI, so it carries the GSI's (SYSTEM_IMG=system.img)
if [ -n "${SYSTEM_IMG:-}" ]; then
	fp=$(debugfs -R "cat /system/build.prop" "$SYSTEM_IMG" 2>/dev/null | sed -n 's/^ro.system.build.fingerprint=//p')
	[ -n "$fp" ] && sed -i "s|^ro.vendor.build.fingerprint=.*|ro.vendor.build.fingerprint=$fp|" $tmp/new
fi
# /data is plain ext4 (no project quota, no casefolding)
sed -i 's/^external_storage.projid.enabled=.*/external_storage.projid.enabled=0/; s/^external_storage.casefold.enabled=.*/external_storage.casefold.enabled=0/' $tmp/new
cat >> $tmp/new <<-EOF
# unkernel
ro.zygote.disable_gl_preload=1
# slow emulated hardware: the framework scales its watchdog and ANR
# timeouts by this (as Cuttlefish and the emulator do)
ro.hw_timeout_multiplier=10
# /data is set up before init (no fstab for vold to mount): plain, so
# init.rc's zygote-start takes its unencrypted branch
ro.crypto.state=unencrypted
# no ashmem in mainline kernels: libcutils' ashmem on memfd (FMQs, ...)
sys.use_memfd=true
EOF
if [ -n "$gfx" ]; then
	hwc_name=ranchu
	[ -z "${HWC:-}" ] || hwc_name=unkernel
	cat >> $tmp/new <<-EOF
	# graphics: Mesa (EGL/GLES 3.0), minigbm gralloc, and the composer in
	# client mode on KMS (ro.* set here win over init.ranchu.rc's setprops)
	ro.hardware.egl=mesa
	ro.hardware.gralloc=minigbm
	ro.vendor.hwcomposer.mode=client
	ro.opengles.version=196608
	# the composer module: hwcomposer.unkernel (hwc/, client composition
	# shown on /dev/dri/card0 with KMS) when given, else the emulator's
	ro.hardware.hwcomposer=$hwc_name
	ro.sf.lcd_density=240
	# minigbm allocates on card0 (Mesa's GBM falls back to kms_swrast and
	# dumb buffers there when the GPU has no 3D), the device the composer
	# shows them on
	gralloc.gbm.device=/dev/dri/card0
	# no shader cache priming at boot (slow on a software renderer)
	service.sf.prime_shader_cache=0
	# no boot animation: on one emulated CPU with software rendering its 60
	# fps starve zygote and system_server (the screen stays dark until the
	# launcher draws)
	debug.sf.nobootanimation=1
	# disable expensive multi-pass background blur in SurfaceFlinger
	ro.surface_flinger.supports_background_blur=0
	EOF
fi
replace /build.prop

# Precompile the combined SELinux policy (platform + mapping + vendor) so
# Android's init skips running /system/bin/secilc (~4-5s) on every boot.
# Uses the GSI's own arm64 secilc + bootstrap linker so the policy header
# flags match Android's libsepol (host secilc omits ANDROID_NETLINK flags).
if [ -n "${SYSTEM_IMG:-}" ] && [ "$(uname -m)" = aarch64 ]; then
	mkdir -p "$tmp/se/bin" "$tmp/se/lib64"
	vers=$(debugfs -R "cat /etc/selinux/plat_sepolicy_vers.txt" "$out" 2>/dev/null | tr -d '\r\n')
	debugfs -R "dump /system/bin/secilc $tmp/se/bin/secilc" "$SYSTEM_IMG" 2>/dev/null
	debugfs -R "dump /system/bin/bootstrap/linker64 $tmp/se/bin/linker64" "$SYSTEM_IMG" 2>/dev/null
	for lib in libc.so libm.so libdl.so; do
		debugfs -R "dump /system/lib64/bootstrap/$lib $tmp/se/lib64/$lib" "$SYSTEM_IMG" 2>/dev/null
	done
	chmod 755 "$tmp/se/bin/secilc" "$tmp/se/bin/linker64"
	debugfs -R "dump /system/etc/selinux/plat_sepolicy.cil $tmp/se/plat.cil" "$SYSTEM_IMG" 2>/dev/null
	debugfs -R "dump /system/etc/selinux/mapping/${vers}.cil $tmp/se/mapping.cil" "$SYSTEM_IMG" 2>/dev/null
	debugfs -R "dump /system/etc/selinux/plat_sepolicy_and_mapping.sha256 $tmp/se/sha256" "$SYSTEM_IMG" 2>/dev/null
	debugfs -R "dump /etc/selinux/plat_pub_versioned.cil $tmp/se/plat_pub.cil" "$out" 2>/dev/null
	debugfs -R "dump /etc/selinux/vendor_sepolicy.cil $tmp/se/vendor.cil" "$out" 2>/dev/null
	LD_LIBRARY_PATH="$tmp/se/lib64" "$tmp/se/bin/linker64" "$tmp/se/bin/secilc" \
		"$tmp/se/plat.cil" -m -M true -G -N -O -c 30 \
		"$tmp/se/mapping.cil" "$tmp/se/plat_pub.cil" "$tmp/se/vendor.cil" \
		-o "$tmp/new" -f /dev/null
	replace /etc/selinux/precompiled_sepolicy
	cp "$tmp/se/sha256" "$tmp/new"
	replace /etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256
fi

# fstab.ranchu mounts the emulator's virtio disks; /data, /metadata and the
# rest are set up before init runs.
echo "# unkernel: partitions are mounted before init" > $tmp/new
replace /etc/fstab.ranchu

# init.ranchu.rc explicitly calls `start` on QEMU-pipe services, which
# bypasses `stop` (SVC_DISABLED) in early-init. Comment those starts out so
# they never run and fail during boot.
debugfs -R "cat /etc/init/hw/init.ranchu.rc" "$out" 2>/dev/null \
	| sed -E 's/^([[:space:]]*start (qemu-props|qemu-adb-keys|qemu-device-state|ranchu-setup))([[:space:]]|$)/# unkernel: \1\3/' \
	> $tmp/new
replace /etc/init/hw/init.ranchu.rc

# The services that cannot run here: the emulator HALs and daemons that need
# QEMU pipes/virtual devices (camera, atrace, sensors, goldfish logcat/props,
# radio/wifi/biometrics/nnapi/contexthub/usb; audio runs on the ALSA card
# --sound gives and is stopped on first restart when absent), and without a
# graphics stack surfaceflinger and the composer too. A stop before a service
# first starts disables it (class_start skips it), so its death never runs its
# onrestart actions: surfaceflinger's restarts zygote (and so system_server),
# whose restart restarts netd, whose restart restarts zygote again.
# media (mediaserver) exits 127 at once on this GSI and init restarts it
# without pause, which starves everything else.
unavailable="vendor.camera-provider-2-4 vendor.camera-provider-2-7-google \
	vendor.atrace-hal-1-0 vendor.sensors-hal-2-1-multihal media btlinux-1.1 \
	qemu-props qemu-adb-keys qemu-device-state ranchu-setup goldfish-logcat bt_vhci_forwarder \
	android-hardware-media-c2-goldfish-hal-1-0 vendor.wifi_hal_legacy vendor.ril-daemon \
	neuralnetworks_hal_service_sample_all neuralnetworks_hal_service_sample_limited \
	vendor.face-hal-1-0-default vendor.fps_hal vendor.contexthub-hal-1-1-mock vendor.usb-hal-1-0"
if [ -n "$gfx" ]; then
	# the emulator's gralloc (goldfish) gives way to minigbm
	unavailable="$unavailable vendor.gralloc-3-0"
else
	unavailable="$unavailable surfaceflinger vendor.hwcomposer-2-4"
fi
cat > $tmp/new <<-'EOF'
#!/vendor/bin/sh
# Disable background / hardwareless AOSP packages once on /data so subsequent
# boots skip their BOOT_COMPLETED broadcasts and process spawns.
[ "$(/system/bin/getprop persist.vendor.unkernel.trimmed)" = "1" ] && exit 0
/system/bin/cmd package list packages android >/dev/null 2>&1 || exit 1
for pkg in \
	com.android.emulator.multidisplay \
	com.android.traceur \
	com.android.printspooler \
	com.android.cellbroadcastreceiver \
	com.android.cellbroadcastreceiver.module \
	com.android.dynsystem \
	com.android.imsserviceentitlement \
	com.android.managedprovisioning \
	com.android.onetimeinitializer \
	com.android.remoteprovisioner \
	com.android.statementservice \
	com.android.se \
	com.android.nfc \
	com.android.camera2; do
	/system/bin/cmd package disable-user --user 0 "$pkg" >/dev/null 2>&1 || true
done
/system/bin/setprop persist.vendor.unkernel.trimmed 1
EOF
add /bin/init.unkernel-trim.sh u:object_r:goldfish_setup_exec:s0 755

{
	echo "# unkernel"
	echo
	echo "# no ashmem in mainline kernels: libcutils' ashmem on memfd (FMQs, ...);"
	echo "# init.rc sets sys.use_memfd false in post-fs-data, before vendor rc files"
	echo "# run theirs and before the class hal and core services start"
	echo "on post-fs-data"
	echo "    setprop sys.use_memfd true"
	echo
	echo "# /data is mounted before init, so no mount_all --late reports it: say"
	echo "# what it would for an unencrypted /data (init.rc then starts the"
	echo "# main and late_start classes: installd, ...)"
	echo "on late-fs"
	echo "    trigger nonencrypted"
	echo
	echo "# services that cannot run here"
	echo "on early-init"
	for svc in $unavailable; do echo "    stop $svc"; done
	echo
	echo "# and should one be started anyway, stop it once it fails"
	for svc in $unavailable; do
		printf 'on property:init.svc.%s=restarting\n    stop %s\n\n' "$svc" "$svc"
	done
	echo "# without --sound, vendor.audio-hal aborts every few seconds and its"
	echo "# onrestart restarts audioserver in a loop: stop both after one failure"
	echo "# (still runs normally when an ALSA card is attached)"
	echo "on property:init.svc.vendor.audio-hal=restarting"
	echo "    stop vendor.audio-hal"
	echo "    stop audioserver"
	echo
	echo "# one-time post-boot trim of hardwareless/background AOSP packages on /data"
	echo "service unkernel-trim /vendor/bin/init.unkernel-trim.sh"
	echo "    user root"
	echo "    group root"
	echo "    oneshot"
	echo "    disabled"
	echo
	echo "on property:sys.boot_completed=1"
	echo "    start unkernel-trim"
	echo
	if [ -n "$gfx" ]; then
		cat <<-EOF
		# minigbm gralloc on Mesa's GBM (from Waydroid)
		service vendor.graphics.allocator-4-0 /vendor/bin/hw/android.hardware.graphics.allocator@4.0-service.minigbm_gbm_mesa
		    interface android.hardware.graphics.allocator@4.0::IAllocator default
		    class hal animation
		    user system
		    group graphics drmrpc
		    capabilities SYS_NICE
		    onrestart restart surfaceflinger
		    task_profiles ServiceCapacityLow
		    disabled

		# card0's first opener becomes DRM master, which the composer needs:
		# the allocator (which opens card0 too) starts once the composer has it
		on property:vendor.unkernel.hwc.ready=1
		    start vendor.graphics.allocator-4-0
		EOF
	fi
} > $tmp/new
add /etc/init/unkernel.rc u:object_r:vendor_configs_file:s0

if [ -n "$gfx" ]; then
	# Mesa: EGL/GLES, the gallium drivers and their libraries, GBM (dlopened
	# by minigbm) and its backend
	for f in /lib64/egl/libEGL_mesa.so /lib64/egl/libGLESv1_CM_mesa.so /lib64/egl/libGLESv2_mesa.so \
		/lib64/libgallium_dri.so /lib64/libLLVM22.so /lib64/libdrm.so /lib64/libdrm_amdgpu.so \
		/lib64/libdrm_radeon.so /lib64/libgbm_mesa.so /lib64/libgbm_mesa_wrapper.so /lib64/dri_gbm.so \
		/lib64/libminigbm_gralloc_gbm_mesa.so \
		/lib64/hw/android.hardware.graphics.mapper@4.0-impl.minigbm_gbm_mesa.so; do
		import $f
	done
	# the gralloc module under the name ro.hardware.gralloc gives it
	# (Mesa's gralloc helper loads gralloc.<ro.hardware.gralloc>)
	import /lib64/hw/gralloc.minigbm_gbm_mesa.so "" 644 /lib64/hw/gralloc.minigbm.so
	import /bin/hw/android.hardware.graphics.allocator@4.0-service.minigbm_gbm_mesa \
		u:object_r:hal_graphics_allocator_default_exec:s0 755
	if [ -n "${HWC:-}" ]; then
		cp "$HWC" $tmp/new
		add /lib64/hw/hwcomposer.unkernel.so u:object_r:same_process_hal_file:s0
	fi
	if [ -n "${WLANDR:-}" ]; then
		cp "$WLANDR" $tmp/new
		add /bin/wlandr u:object_r:vendor_file:s0 755
	fi
fi

# Device manifest: upgrade allocator/mapper 3.0 -> 4.0 when Mesa/minigbm is
# present, and undeclare optional HALs that cannot run here so the framework
# does not block waiting for them.
debugfs -R "cat /etc/vintf/manifest.xml" "$out" 2>/dev/null > $tmp/manifest
python3 -I - $tmp/manifest "${gfx:+1}" > $tmp/new <<-'EOF'
import re, sys
s = open(sys.argv[1]).read()
if sys.argv[2]:
    for name in ("allocator", "mapper"):
        pat = r"(<name>android\.hardware\.graphics\.%s</name>.*?<version>)3\.0(</version>)" % name
        s, n = re.subn(pat, r"\g<1>4.0\g<2>", s, count=1, flags=re.S)
        assert n == 1, name
for pat in (
    r"sensors",
    r"bluetooth",
    r"bluetooth\.audio",
    r"camera\.provider",
    r"media\.c2",
    r"radio\.[^<]+",
):
    s = re.sub(r"\s*<hal[^>]*>\s*<name>android\.hardware\.%s</name>.*?</hal>" % pat, "", s, flags=re.S)
sys.stdout.write(s)
EOF
replace /etc/vintf/manifest.xml

# No Bluetooth, Wi-Fi, camera, or fingerprint hardware here: without their
# feature XMLs system_server skips starting those subsystems altogether.
for f in \
	android.hardware.bluetooth.xml \
	android.hardware.bluetooth_le.xml \
	android.hardware.camera.ar.xml \
	android.hardware.camera.concurrent.xml \
	android.hardware.camera.flash-autofocus.xml \
	android.hardware.camera.front.xml \
	android.hardware.camera.full.xml \
	android.hardware.camera.raw.xml \
	android.hardware.fingerprint.xml \
	android.hardware.wifi.xml \
	android.hardware.wifi.direct.xml \
	android.hardware.wifi.passpoint.xml; do
	printf '<?xml version="1.0" encoding="utf-8"?>\n<permissions>\n</permissions>\n' > $tmp/new
	replace /etc/permissions/$f
done
# Networking is ethernet (unkernel's kwnet, eth0, DHCP from the host's
# user-mode stack): with the feature, system_server runs EthernetService,
# which brings eth0 up and gets it an address with Android's own DHCP client
printf '<?xml version="1.0" encoding="utf-8"?>\n<permissions>\n    <feature name="android.hardware.ethernet" />\n</permissions>\n' > $tmp/new
add /etc/permissions/android.hardware.ethernet.xml u:object_r:vendor_configs_file:s0
# The emulator's connectivity overlay sets config_ethernet_interfaces to
# "eth0;11,12,14;;" (its eth0 is the radio's private link): without
# NOT_RESTRICTED (13) no app's request matches, so ethernet never starts
# DHCP. Without the overlay eth0 gets the default, unrestricted capabilities.
debugfs -w -R "rm /overlay/goldfish_overlay_connectivity_gsi.apk" "$out" >/dev/null 2>&1
echo "removed /overlay/goldfish_overlay_connectivity_gsi.apk"
# handheld_core_hardware.xml declares absent hardware features too
debugfs -R "cat /etc/permissions/handheld_core_hardware.xml" "$out" 2>/dev/null \
	| grep -vE 'name="android\.(hardware\.(bluetooth|camera|location\.gps|sensor\.|telephony)|software\.(telecom|print))' > $tmp/new
replace /etc/permissions/handheld_core_hardware.xml
# Empty fragment manifests for disabled optional HALs so VINTF stays clean and
# the framework does not wait for services that are intentionally stopped.
for f in \
	android.hardware.atrace@1.0-service.xml \
	android.hardware.biometrics.fingerprint@2.1-service.xml \
	android.hardware.camera.provider@2.7-service-google.xml \
	android.hardware.contexthub@1.1.xml \
	android.hardware.gnss@2.0-service.ranchu.xml \
	android.hardware.neuralnetworks@1.3-service-sample-all.xml \
	android.hardware.neuralnetworks@1.3-service-sample-limited.xml \
	android.hardware.sensors@2.1-multihal.xml \
	android.hardware.usb@1.0-service.xml \
	android.hardware.wifi.hostapd.xml \
	android.hardware.wifi.supplicant.xml \
	android.hardware.wifi@1.0-service.xml \
	manifest_face_default.xml; do
	printf '<manifest version="1.0" type="device">\n</manifest>\n' > $tmp/new
	replace /etc/vintf/manifest/$f
done
if false; then :
fi

debugfs -R "cat /build.prop" "$out" 2>/dev/null | grep -E "^ro.zygote|^ro.apex.updatable|disable_gl|^ro.hardware|hwcomposer"
e2fsck -fn "$out" 2>&1 | tail -1
rm -rf "$tmp"
