#!/bin/sh
# SPDX-License-Identifier: MIT
# Check alsa-abi.h against the host's <sound/asound.h> (linux-libc-dev), on
# a 64-bit host: same struct sizes, offsets, constants and ioctl numbers.
#   docker/audio-hal/check-abi.sh
set -e
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cc -DKERNEL_HEADERS -o "$work/kernel" "$here/abi-dump.c"
cc -I"$here" -o "$work/ours" "$here/abi-dump.c"
"$work/kernel" > "$work/kernel.txt"
"$work/ours" > "$work/ours.txt"
diff -u "$work/kernel.txt" "$work/ours.txt" && echo "alsa-abi.h matches the host's sound/asound.h"
