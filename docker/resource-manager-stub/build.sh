#!/bin/sh
# SPDX-License-Identifier: MIT
# Build ../android-media-rm.dex.gz, the dex android-media.sh runs in the guest.
# Needs a JDK (javac) and d8 (Android build-tools, or R8's jar:
# D8="java -cp r8.jar com.android.tools.r8.D8").
#   docker/resource-manager-stub/build.sh
set -e
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/stubs" "$work/cls" "$work/dex"
javac --release 8 -d "$work/stubs" $(find "$here/android-stubs" -name '*.java')
javac --release 8 -cp "$work/stubs" -d "$work/cls" "$here/ResourceManagerStub.java"
${D8:-d8} --min-api 26 --output "$work/dex" "$work/cls/ResourceManagerStub.class"
gzip -9nc "$work/dex/classes.dex" > "$here/../android-media-rm.dex.gz"
echo "wrote $(CDPATH= cd -- "$here/.." && pwd)/android-media-rm.dex.gz"
