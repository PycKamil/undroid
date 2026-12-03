#!/bin/sh
# SPDX-License-Identifier: MIT
# Build ../android-audio-hal.so.gz: audio.primary.default.so for arm64
# Android, which android-audio.sh puts over the image's stub HAL. Needs clang
# and lld (any recent LLVM; CLANG=/path/to/clang, LLD=/path/to/ld.lld). The
# HAL links libc and liblog only: empty stand-ins with those sonames and the
# symbols it uses are made here, so nothing from Android is needed to build.
#   docker/audio-hal/build.sh
set -e
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
CLANG=${CLANG:-clang}
LLD=${LLD:-ld.lld}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
target=--target=aarch64-linux-android33

cat > "$work/libc.c" <<'C'
void *calloc(void) { return 0; }
void free(void) {}
char *strdup(void) { return 0; }
int strcmp(void) { return 0; }
void *memset(void) { return 0; }
int open(void) { return 0; }
int close(void) { return 0; }
int ioctl(void) { return 0; }
int *__errno(void) { return 0; }
int clock_gettime(void) { return 0; }
int usleep(void) { return 0; }
C
echo 'int __android_log_print(void) { return 0; }' > "$work/liblog.c"
for lib in libc liblog; do
	$CLANG $target -O0 -fPIC -fno-builtin -w -c "$work/$lib.c" -o "$work/$lib.o"
	$LLD -shared -soname $lib.so -o "$work/$lib.so" "$work/$lib.o"
done

$CLANG $target -O2 -fPIC -ffreestanding -fno-builtin -Wall -Wno-unused-parameter -I"$here" -c "$here/undroid_audio_hw.c" -o "$work/hal.o"
$LLD -shared -soname audio.primary.default.so --hash-style=both -z noexecstack -z now -z relro \
	-o "$work/audio.primary.default.so" "$work/hal.o" "$work/libc.so" "$work/liblog.so"
gzip -9nc "$work/audio.primary.default.so" > "$here/../android-audio-hal.so.gz"
echo "wrote $(CDPATH= cd -- "$here/.." && pwd)/android-audio-hal.so.gz"
