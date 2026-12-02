#!/bin/sh
set -e
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
chmod +x "$root/scripts/restore-trebuchet-widgets.docker.sh"
docker run --rm \
  -v "$root:/src" \
  -v "$root/run:/img" \
  -v "$root/.build/tmp-data:/tdata" \
  undroid-kernel-build bash /src/scripts/restore-trebuchet-widgets.docker.sh
