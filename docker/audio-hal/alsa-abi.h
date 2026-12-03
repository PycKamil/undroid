// SPDX-License-Identifier: MIT
// The part of the ALSA uapi (<sound/asound.h>, GPL-2.0 WITH Linux-syscall-note)
// the HAL uses, written out so the build needs no kernel headers. Same
// names as the kernel's; check-abi.sh compares it with the host's headers.
#ifndef ALSA_ABI_H
#define ALSA_ABI_H
#include <stdint.h>
#define _IOC(dir, type, nr, size) (((unsigned)(dir) << 30) | ((unsigned)(size) << 16) | ((type) << 8) | (nr))
#define _IOC_WRITE 1
#define _IOC_READ 2
struct snd_mask { uint32_t bits[8]; };
struct snd_interval { unsigned int min, max; unsigned int openmin : 1, openmax : 1, integer : 1, empty : 1; };
#define SNDRV_PCM_HW_PARAM_ACCESS 0
#define SNDRV_PCM_HW_PARAM_FORMAT 1
#define SNDRV_PCM_HW_PARAM_SUBFORMAT 2
#define SNDRV_PCM_HW_PARAM_LAST_MASK 2
#define SNDRV_PCM_HW_PARAM_FIRST_MASK 0
#define SNDRV_PCM_HW_PARAM_SAMPLE_BITS 8
#define SNDRV_PCM_HW_PARAM_FIRST_INTERVAL 8
#define SNDRV_PCM_HW_PARAM_FRAME_BITS 9
#define SNDRV_PCM_HW_PARAM_CHANNELS 10
#define SNDRV_PCM_HW_PARAM_RATE 11
#define SNDRV_PCM_HW_PARAM_PERIOD_SIZE 13
#define SNDRV_PCM_HW_PARAM_PERIODS 15
#define SNDRV_PCM_HW_PARAM_LAST_INTERVAL 19
struct snd_pcm_hw_params {
	unsigned int flags;
	struct snd_mask masks[SNDRV_PCM_HW_PARAM_LAST_MASK - SNDRV_PCM_HW_PARAM_FIRST_MASK + 1];
	struct snd_mask mres[5];
	struct snd_interval intervals[SNDRV_PCM_HW_PARAM_LAST_INTERVAL - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL + 1];
	struct snd_interval ires[9];
	unsigned int rmask, cmask, info, msbits, rate_num, rate_den;
	unsigned long fifo_size;
	unsigned char sync[16];
	unsigned char reserved[48];
};
struct snd_xferi { long result; void *buf; unsigned long frames; };
#define SNDRV_PCM_ACCESS_RW_INTERLEAVED 3
#define SNDRV_PCM_FORMAT_S16_LE 2
#define SNDRV_PCM_SUBFORMAT_STD 0
#define SNDRV_PCM_IOCTL_HW_PARAMS _IOC(_IOC_READ | _IOC_WRITE, 'A', 0x11, sizeof(struct snd_pcm_hw_params))
#define SNDRV_PCM_IOCTL_DELAY _IOC(_IOC_READ, 'A', 0x21, sizeof(long))
#define SNDRV_PCM_IOCTL_PREPARE _IOC(0, 'A', 0x40, 0)
#define SNDRV_PCM_IOCTL_DROP _IOC(0, 'A', 0x43, 0)
#define SNDRV_PCM_IOCTL_WRITEI_FRAMES _IOC(_IOC_WRITE, 'A', 0x50, sizeof(struct snd_xferi))

#endif
