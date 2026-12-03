#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Guest side (Alpine, root), called by android-init.sh before Android's init
# starts: what video and audio playback need in the image's Android.
#   android-media.sh
A=${A:-/android}
U=$A/system/etc/init/undroid-launcher.rc

# Codec2 decoders. The vendor build.prop turns Codec2 off
# (debug.stagefright.ccodec=0) and OMX is gone, so the codec list is empty
# and apps cannot decode video. Turn it on. There is no ION or dma-buf heap
# in this kernel, so the codec's buffers come from gralloc (BLOB buffers)
# instead: the pool mask is ION | BUFFERQUEUE | BLOB (bits 16, 18, 19).
P=$A/vendor/build.prop
if [ -f $P ] && ! grep -q '^# undroid media' $P; then
	{ sed '/^debug\.stagefright\.ccodec=/d;/^debug\.stagefright\.c2-poolmask=/d' $P
	  echo '# undroid media'
	  echo 'debug.stagefright.ccodec=4'
	  echo 'debug.stagefright.c2-poolmask=851968'; } > /tmp/vendor-media.prop
	mount --bind /tmp/vendor-media.prop $P
	echo "media: Codec2 decoders on, gralloc BLOB pool"
fi
