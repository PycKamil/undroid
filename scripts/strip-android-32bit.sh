#!/bin/sh
# SPDX-License-Identifier: MIT
# Drop leftover 32-bit trees from the Waydroid system/vendor images.
#   scripts/strip-android-32bit.sh
set -e
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
web=$root/run
[ -f "$web/system.img" ] || { echo "missing $web/system.img" >&2; exit 1; }
[ -f "$web/vendor.img" ] || { echo "missing $web/vendor.img" >&2; exit 1; }

docker run --rm --privileged \
  -v "$root/docker:/d:ro" \
  -v "$web:/img" \
  undroid-kernel-build \
  /d/android-strip32.sh /img/system.img /img/vendor.img
