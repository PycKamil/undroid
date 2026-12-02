#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Drop 32-bit trees from Waydroid's arm64 system/vendor images. kwemu runs
# AArch64 only (zygote64, no armeabi-v7a), but the images still ship a full
# 32-bit userspace: /system/lib, flattened APEX lib/, /vendor/lib (Mesa),
# oat/arm, and the 32-bit linker/HALs.
#   android-strip32.sh system.img [vendor.img ...]
# Loop-mounts, so run privileged (scripts/strip-android-32bit.sh does).
set -euo pipefail

[ $# -ge 1 ] || { echo "usage: android-strip32.sh IMAGE [IMAGE ...]" >&2; exit 1; }

# ELF32 regular files under DIR (not lib64, not *64 names).
elf32_files() {
	python3 - "$1" <<'PY'
import os, sys
root = sys.argv[1]
if not os.path.isdir(root):
	raise SystemExit
for dirpath, dirnames, filenames in os.walk(root):
	dirnames[:] = [d for d in dirnames if d != "lib64" and not d.endswith("64")]
	for name in filenames:
		path = os.path.join(dirpath, name)
		if os.path.islink(path) or not os.path.isfile(path):
			continue
		try:
			with open(path, "rb") as f:
				mag = f.read(5)
		except OSError:
			continue
		if mag[:4] == b"\x7fELF" and mag[4] == 1:
			print(path)
PY
}

empty_dir() {
	local d=$1
	[ -d "$d" ] || return 0
	find "$d" -mindepth 1 -delete
}

bytes() {
	python3 - "$1" <<'PY'
import os, sys
n = 0
root = sys.argv[1]
if os.path.isdir(root):
	for dp, dns, fns in os.walk(root):
		for f in fns:
			p = os.path.join(dp, f)
			try:
				n += os.lstat(p).st_size
			except OSError:
				pass
elif os.path.lexists(root):
	n = os.lstat(root).st_size
print(n)
PY
}

shrink() {
	local img=$1 slack_mib=${2:-64}
	e2fsck -fy "$img" >/dev/null 2>&1 || true
	python3 - "$img" "$slack_mib" <<'PY'
import re, subprocess, sys
img, slack = sys.argv[1], int(sys.argv[2])

def info(path):
    out = subprocess.check_output(["dumpe2fs", "-h", path], stderr=subprocess.DEVNULL, text=True)
    vals = dict(re.findall(r"^([A-Za-z ]+):\s+(\d+)$", out, re.M))
    bs = int(vals["Block size"])
    blocks = int(vals["Block count"])
    used = (blocks - int(vals["Free blocks"])) * bs
    return bs, blocks, used

bs, blocks, used = info(img)
cur_mib = blocks * bs // (1024 * 1024)
# Read-only loop images: don't keep 5% reserved for root. Then
# resize2fs -M is the real floor; grow by slack for later debugfs writes.
subprocess.check_call(["tune2fs", "-m", "0", img], stdout=subprocess.DEVNULL)
print(f"resize2fs -M from {cur_mib} MiB (used {used // (1024*1024)} MiB)")
subprocess.check_call(["resize2fs", "-M", img])
bs, blocks, used = info(img)
min_mib = (blocks * bs + 1024 * 1024 - 1) // (1024 * 1024)
target = (min_mib + slack + 15) // 16 * 16
if target > min_mib:
    print(f"grow {min_mib} -> {target} MiB (+{slack} MiB slack)")
    subprocess.check_call(["resize2fs", img, f"{target}M"])
else:
    print(f"left at {min_mib} MiB")
PY
}

strip_image() {
	local img=$1
	local mnt
	mnt=$(mktemp -d)
	echo "=== $img ($(du -h "$img" | awk '{print $1}'))"
	e2fsck -fy "$img" >/dev/null 2>&1 || true
	mount -o loop,rw "$img" "$mnt"
	# system-as-root vs a vendor partition: 32-bit libs live at lib/ or
	# system/lib/; never touch lib64.
	local sys=$mnt
	[ -d "$mnt/system/lib" ] && sys=$mnt/system

	local removed=0 n d f p
	local -A seen_prop=()
	# Unique real paths: system-as-root /lib -> /system/lib.
	local -A seen=()
	for d in \
		"$sys/lib" \
		"$sys/product/lib" \
		"$sys/system_ext/lib" \
		"$mnt/lib"
	do
		[ -d "$d" ] || continue
		case $(readlink -f "$d") in
		*/lib64) continue ;;
		esac
		f=$(readlink -f "$d")
		[ -z "${seen[$f]:-}" ] || continue
		seen[$f]=1
		n=$(bytes "$d")
		echo "  rm contents of $d ($(python3 -c "print(f'{$n/1024/1024:.1f} MiB')"))"
		empty_dir "$d"
		removed=$((removed + n))
	done

	# Flattened APEXes ship both ABIs; leave lib64, drop lib/.
	if [ -d "$sys/apex" ]; then
		for d in "$sys/apex"/*/lib; do
			[ -d "$d" ] || continue
			n=$(bytes "$d")
			[ "$n" -gt 0 ] || continue
			echo "  rm contents of $d ($(python3 -c "print(f'{$n/1024/1024:.1f} MiB')"))"
			empty_dir "$d"
			removed=$((removed + n))
		done
	fi

	# 32-bit oat / ART images
	while IFS= read -r d; do
		n=$(bytes "$d")
		echo "  rm $d ($(python3 -c "print(f'{$n/1024/1024:.1f} MiB')"))"
		rm -rf "$d"
		removed=$((removed + n))
	done < <(find "$sys" \( -type d -path '*/oat/arm' -o -type d -path '*/framework/arm' \) 2>/dev/null || true)

	# 32-bit bootstrap linker (keep linker64 and linkerconfig)
	if [ -e "$sys/bin/bootstrap/linker" ]; then
		n=$(bytes "$sys/bin/bootstrap/linker")
		rm -f "$sys/bin/bootstrap/linker" "$sys/bin/bootstrap/linker_asan"
		removed=$((removed + n))
		echo "  rm bin/bootstrap/linker"
	fi

	# ELF32 binaries (app_process32, boringssl_self_test32, 32-bit HALs, …)
	local -A seen_bins=()
	for d in "$sys/bin" "$mnt/bin" "$sys/apex"; do
		[ -d "$d" ] || continue
		f=$(readlink -f "$d")
		[ -z "${seen_bins[$f]:-}" ] || continue
		seen_bins[$f]=1
		while IFS= read -r f; do
			[ -n "$f" ] || continue
			n=$(bytes "$f")
			rm -f "$f"
			removed=$((removed + n))
			echo "  rm ELF32 ${f#"$mnt"}"
		done < <(elf32_files "$d")
	done
	# dangling 32-bit linker / app_process32 aliases
	rm -f "$sys/bin/linker" "$sys/bin/app_process32" 2>/dev/null || true

	# ABI lists on the partition's build.prop (vendor already sets the
	# product lists; the system image still advertised armeabi-v7a).
	# ro.zygote stays zygote64_32: init imports init.${ro.zygote}.rc, and
	# Waydroid ships that file, not init.zygote64.rc. android-init.sh drops
	# the 32-bit secondary zygote at boot.
	for f in \
		"$sys/build.prop" \
		"$sys/system/build.prop" \
		"$mnt/build.prop"
	do
		[ -f "$f" ] || continue
		p=$(readlink -f "$f")
		[ -z "${seen_prop[$p]:-}" ] || continue
		seen_prop[$p]=1
		sed -i \
			-e 's/^ro\.system\.product\.cpu\.abilist=.*/ro.system.product.cpu.abilist=arm64-v8a/' \
			-e 's/^ro\.system\.product\.cpu\.abilist32=.*/ro.system.product.cpu.abilist32=/' \
			-e 's/^ro\.vendor\.product\.cpu\.abilist=.*/ro.vendor.product.cpu.abilist=arm64-v8a/' \
			-e 's/^ro\.vendor\.product\.cpu\.abilist32=.*/ro.vendor.product.cpu.abilist32=/' \
			-e 's/^ro\.product\.cpu\.abilist=.*/ro.product.cpu.abilist=arm64-v8a/' \
			-e 's/^ro\.product\.cpu\.abilist32=.*/ro.product.cpu.abilist32=/' \
			"$f"
		echo "  patched $f"
	done

	umount "$mnt"
	rmdir "$mnt"
	echo "  dropped $(python3 -c "print(f'{$removed/1024/1024:.1f}')") MiB of 32-bit files"
	shrink "$img" 64
	e2fsck -fn "$img" 2>&1 | tail -1
	echo "  now $(du -h "$img" | awk '{print $1}')"
}

for img in "$@"; do
	[ -f "$img" ] || { echo "missing $img" >&2; exit 1; }
	strip_image "$img"
done
