// SPDX-License-Identifier: MIT
// Prints the ALSA numbers the HAL relies on, from the kernel's header
// (-DKERNEL_HEADERS) or from alsa-abi.h. check-abi.sh diffs the two.
#include <stdio.h>
#include <stddef.h>
#ifdef KERNEL_HEADERS
#include <sys/ioctl.h>
#include <sound/asound.h>
#else
#include "alsa-abi.h"
#endif
#define N(x) printf(#x " %lu\n", (unsigned long)(x))
int main(void) {
	N(sizeof(struct snd_pcm_hw_params)); N(sizeof(struct snd_mask)); N(sizeof(struct snd_interval));
	N(offsetof(struct snd_pcm_hw_params, intervals)); N(offsetof(struct snd_pcm_hw_params, rmask));
	N(offsetof(struct snd_pcm_hw_params, fifo_size)); N(sizeof(struct snd_xferi));
	N(SNDRV_PCM_HW_PARAM_FIRST_MASK); N(SNDRV_PCM_HW_PARAM_LAST_MASK); N(SNDRV_PCM_HW_PARAM_FIRST_INTERVAL);
	N(SNDRV_PCM_HW_PARAM_LAST_INTERVAL); N(SNDRV_PCM_HW_PARAM_ACCESS); N(SNDRV_PCM_HW_PARAM_FORMAT);
	N(SNDRV_PCM_HW_PARAM_SUBFORMAT); N(SNDRV_PCM_HW_PARAM_SAMPLE_BITS); N(SNDRV_PCM_HW_PARAM_FRAME_BITS);
	N(SNDRV_PCM_HW_PARAM_CHANNELS); N(SNDRV_PCM_HW_PARAM_RATE); N(SNDRV_PCM_HW_PARAM_PERIOD_SIZE);
	N(SNDRV_PCM_HW_PARAM_PERIODS); N(SNDRV_PCM_ACCESS_RW_INTERLEAVED); N(SNDRV_PCM_FORMAT_S16_LE);
	N(SNDRV_PCM_SUBFORMAT_STD); N(SNDRV_PCM_IOCTL_HW_PARAMS); N(SNDRV_PCM_IOCTL_DELAY); N(SNDRV_PCM_IOCTL_PREPARE);
	N(SNDRV_PCM_IOCTL_DROP); N(SNDRV_PCM_IOCTL_WRITEI_FRAMES);
	return 0;
}
