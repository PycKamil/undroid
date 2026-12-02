#!/bin/sh
# SPDX-License-Identifier: MIT
# Build the tiny "Install WebView" app, strip 32-bit code from Waydroid's
# WebView APK, and drop the stub into system.img so it shows on the phone.
#   scripts/prepare-webview.sh
set -e
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
web=$root/run
stub=$root/scripts/webview-stub
img=$web/system.img
full=$web/system.img.full
[ -f "$img" ] || { echo "missing $img" >&2; exit 1; }
[ -f "$full" ] || { echo "missing $full (unstripped Waydroid system.img)" >&2; exit 1; }

docker run --rm -i -v "$root:/src" -v "$web:/img" undroid-kernel-build bash -s <<'BASH'
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq aapt apksigner dalvik-exchange openjdk-21-jdk-headless \
  android-sdk-platform-23 zip unzip python3 e2fsprogs zipalign >/dev/null

STUB=/src/scripts/webview-stub
OUT=/img
WORK=/tmp/wv
rm -rf "$WORK"
mkdir -p "$WORK/classes" "$WORK/android" "$WORK/res/mipmap-mdpi" "$WORK/res/mipmap-hdpi"

# Icon: a green "W" so the drawer shortcut is obvious
python3 - <<'PY'
from pathlib import Path
# 48x48 and 72x72 PNG, RGB, no extra deps
import struct, zlib

def png(path, size, rgb=(61, 220, 132)):
    # green field + a white W drawn as a crude bitmap
    rows = []
    for y in range(size):
        row = bytearray([0])  # filter none
        for x in range(size):
            r, g, b = rgb
            # W: four diagonal strokes
            t = (x + 1) / size
            u = (y + 1) / size
            on = False
            # left stroke, mid-left, mid-right, right
            for cx, slope in ((0.18, 1.6), (0.40, -1.6), (0.60, 1.6), (0.82, -1.6)):
                dx = abs((x / size) - cx)
                if 0.22 < u < 0.82 and dx < 0.07 + 0.04 * abs(u - 0.5):
                    on = True
            if on:
                r, g, b = 255, 255, 255
            row += bytes((r, g, b))
        rows.append(bytes(row))
    raw = b"".join(rows)
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
    ihdr = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    Path(path).write_bytes(
        b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    )

png("/tmp/wv/res/mipmap-mdpi/ic_launcher.png", 48)
png("/tmp/wv/res/mipmap-hdpi/ic_launcher.png", 72)
print("icons ok")
PY

# Compile the trampoline against tiny android stubs (device has the real classes)
find "$STUB/android-stubs" -name '*.java' > "$WORK/stubs.list"
find "$STUB" -maxdepth 1 -name '*.java' > "$WORK/src.list"
javac --release 8 -d "$WORK/android" @"$WORK/stubs.list"
javac --release 8 -cp "$WORK/android" -d "$WORK/classes" @"$WORK/src.list"
/usr/lib/android-sdk/build-tools/debian/dx --dex --output="$WORK/classes.dex" "$WORK/classes"

AJAR=$(find /usr/lib/android-sdk/platforms -name android.jar | head -1)
[ -n "$AJAR" ] || { echo "no android.jar" >&2; exit 1; }
# -0 arsc: targetSdk >= 30 rejects a compressed resources.arsc. zipalign then
# puts that stored entry on a 4-byte boundary, which the same check requires.
aapt package -f -M "$STUB/AndroidManifest.xml" -S "$WORK/res" -I "$AJAR" -F "$WORK/unsigned.apk" \
  --min-sdk-version 21 --target-sdk-version 33 -0 arsc
cd "$WORK"
aapt add unsigned.apk classes.dex >/dev/null
zipalign -f -p 4 unsigned.apk aligned.apk

# Debug key used for the stub and the re-signed WebView (AOSP provider lists
# com.android.webview with no signature pin).
keytool -genkeypair -keystore "$WORK/debug.keystore" -alias android -storepass android \
  -keypass android -keyalg RSA -keysize 2048 -validity 10000 \
  -dname "CN=Undroid" -noprompt >/dev/null
apksigner sign --ks "$WORK/debug.keystore" --ks-pass pass:android --key-pass pass:android \
  --out "$OUT/install-webview.apk" "$WORK/aligned.apk"
apksigner verify "$OUT/install-webview.apk"
ls -l "$OUT/install-webview.apk"

# WebView APK: extract from the full image if needed, drop 32-bit JNI (this
# Android is arm64-only), re-sign. zip -d keeps remaining entry offsets.
if [ ! -f "$OUT/webview.apk.full" ]; then
  if [ -f "$OUT/webview.apk" ] && [ "$(stat -c %s "$OUT/webview.apk")" -gt 200000000 ]; then
    mv "$OUT/webview.apk" "$OUT/webview.apk.full"
  else
    debugfs -R "dump /system/product/app/webview/webview.apk $OUT/webview.apk.full" /img/system.img.full
  fi
fi
cp -a "$OUT/webview.apk.full" "$WORK/webview.apk"
zip -d "$WORK/webview.apk" "lib/armeabi-v7a/*" >/dev/null || true
apksigner sign --ks "$WORK/debug.keystore" --ks-pass pass:android --key-pass pass:android \
  --out "$OUT/webview.apk" "$WORK/webview.apk"
apksigner verify "$OUT/webview.apk"
ls -l "$OUT/webview.apk" "$OUT/webview.apk.full"

# Put the stub on the system image (product app → shown in the launcher).
label=$WORK/selinux
debugfs -R "ea_get -V /system/product/app/LatinIME/LatinIME.apk security.selinux" /img/system.img \
  2>/dev/null | tr -d '\n' > "$label" || echo -n "u:object_r:system_file:s0" > "$label"
# idempotent: remove a previous stub
debugfs -w -f - /img/system.img >/dev/null 2>&1 <<EOF || true
rm /system/product/app/UndroidWebView/UndroidWebView.apk
rmdir /system/product/app/UndroidWebView
EOF
debugfs -w -f - /img/system.img <<EOF
mkdir /system/product/app/UndroidWebView
write $OUT/install-webview.apk /system/product/app/UndroidWebView/UndroidWebView.apk
ea_set -f $label /system/product/app/UndroidWebView/UndroidWebView.apk security.selinux
EOF
debugfs -R "ls -l /system/product/app/UndroidWebView" /img/system.img
echo "prepare-webview: done"
BASH
