// SPDX-License-Identifier: MIT
/*
 * audio.primary HAL for Undroid (Android 13 on unkernel).
 *
 * AOSP's stub audio.primary.default drops the PCM it is given. This one
 * writes the primary output to the kernel's sound card (/dev/snd/pcmC0D0p,
 * the ALSA device unkernel's sound device appears as), which the page plays
 * through Web Audio. audioserver loads it in its sphal linker namespace,
 * which has libc and liblog and no tinyalsa, so it speaks ALSA through
 * ioctl()s itself. Input stays a stub: silence, at the pace of the clock.
 *
 * Built with build.sh. The HAL structs (hardware/audio.h, LP64) and the
 * ALSA uapi it needs are written out below, so the build needs no Android
 * or kernel headers; check-abi.c compares the ALSA part with the host's.
 */
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include "alsa-abi.h"


typedef long ssize_t;
struct timespec_ { long tv_sec; long tv_nsec; };
extern int open(const char *, int, ...);
extern int close(int);
extern int ioctl(int, int, ...);
extern void *calloc(size_t, size_t);
extern void free(void *);
extern char *strdup(const char *);
extern int strcmp(const char *, const char *);
extern int clock_gettime(int, struct timespec_ *);
extern int usleep(unsigned);
extern int *__errno(void);
extern void *memset(void *, int, size_t);
extern int __android_log_print(int prio, const char *tag, const char *fmt, ...);
#define LOGI(...) __android_log_print(4, "undroid_audio", __VA_ARGS__)
#define LOGW(...) __android_log_print(5, "undroid_audio", __VA_ARGS__)
#define O_RDWR 2
#define O_CLOEXEC 02000000
#define CLOCK_MONOTONIC 1
#define EINVAL 22
#define ENOMEM 12
#define ENOSYS 38
#define EPIPE 32
#define ESTRPIPE 86
#define EAGAIN 11

/* ---- libhardware / audio HAL ABI (hardware/hardware.h, hardware/audio.h, LP64) ---- */
typedef void *fnp;
struct hw_module_t;
struct hw_device_t;
struct hw_module_methods_t { int (*open)(const struct hw_module_t *, const char *, struct hw_device_t **); };
struct hw_module_t {
	uint32_t tag; uint16_t module_api_version; uint16_t hal_api_version;
	const char *id, *name, *author; struct hw_module_methods_t *methods; void *dso; uint64_t reserved[32 - 7];
};
struct hw_device_t { uint32_t tag, version; struct hw_module_t *module; uint64_t reserved[12]; int (*close)(struct hw_device_t *); };
struct audio_module { struct hw_module_t common; };
struct audio_config { uint32_t sample_rate, channel_mask, format; /* offload_info, frame_count follow */ };
struct audio_stream {
	uint32_t (*get_sample_rate)(const struct audio_stream *);
	int (*set_sample_rate)(struct audio_stream *, uint32_t);
	size_t (*get_buffer_size)(const struct audio_stream *);
	uint32_t (*get_channels)(const struct audio_stream *);
	uint32_t (*get_format)(const struct audio_stream *);
	int (*set_format)(struct audio_stream *, uint32_t);
	int (*standby)(struct audio_stream *);
	int (*dump)(const struct audio_stream *, int);
	uint32_t (*get_device)(const struct audio_stream *);
	int (*set_device)(struct audio_stream *, uint32_t);
	int (*set_parameters)(struct audio_stream *, const char *);
	char *(*get_parameters)(const struct audio_stream *, const char *);
	int (*add_audio_effect)(const struct audio_stream *, void *);
	int (*remove_audio_effect)(const struct audio_stream *, void *);
};
struct audio_stream_out {
	struct audio_stream common;
	uint32_t (*get_latency)(const struct audio_stream_out *);
	int (*set_volume)(struct audio_stream_out *, float, float);
	ssize_t (*write)(struct audio_stream_out *, const void *, size_t);
	int (*get_render_position)(const struct audio_stream_out *, uint32_t *);
	int (*get_next_write_timestamp)(const struct audio_stream_out *, int64_t *);
	fnp set_callback, pause, resume, drain, flush;
	int (*get_presentation_position)(const struct audio_stream_out *, uint64_t *, struct timespec_ *);
	fnp start, stop, create_mmap_buffer, get_mmap_position, update_source_metadata, set_event_callback,
	    update_source_metadata_v7, get_dual_mono_mode, set_dual_mono_mode, get_audio_description_mix_level,
	    set_audio_description_mix_level, get_playback_rate_parameters, set_playback_rate_parameters,
	    set_latency_mode, get_recommended_latency_modes, set_latency_mode_callback;
};
struct audio_stream_in {
	struct audio_stream common;
	int (*set_gain)(struct audio_stream_in *, float);
	ssize_t (*read)(struct audio_stream_in *, void *, size_t);
	uint32_t (*get_input_frames_lost)(struct audio_stream_in *);
	fnp get_capture_position, start, stop, create_mmap_buffer, get_mmap_position, get_active_microphones,
	    set_microphone_direction, set_microphone_field_dimension, update_sink_metadata, update_sink_metadata_v7;
};
struct audio_hw_device {
	struct hw_device_t common;
	fnp get_supported_devices;
	int (*init_check)(const struct audio_hw_device *);
	int (*set_voice_volume)(struct audio_hw_device *, float);
	int (*set_master_volume)(struct audio_hw_device *, float);
	int (*get_master_volume)(struct audio_hw_device *, float *);
	int (*set_mode)(struct audio_hw_device *, int);
	int (*set_mic_mute)(struct audio_hw_device *, bool);
	int (*get_mic_mute)(const struct audio_hw_device *, bool *);
	int (*set_parameters)(struct audio_hw_device *, const char *);
	char *(*get_parameters)(const struct audio_hw_device *, const char *);
	size_t (*get_input_buffer_size)(const struct audio_hw_device *, const struct audio_config *);
	int (*open_output_stream)(struct audio_hw_device *, int, uint32_t, uint32_t, struct audio_config *, struct audio_stream_out **, const char *);
	void (*close_output_stream)(struct audio_hw_device *, struct audio_stream_out *);
	int (*open_input_stream)(struct audio_hw_device *, int, uint32_t, struct audio_config *, struct audio_stream_in **, uint32_t, const char *, int);
	void (*close_input_stream)(struct audio_hw_device *, struct audio_stream_in *);
	fnp get_microphones;
	int (*dump)(const struct audio_hw_device *, int);
	int (*set_master_mute)(struct audio_hw_device *, bool);
	int (*get_master_mute)(struct audio_hw_device *, bool *);
	fnp create_audio_patch, release_audio_patch, get_audio_port, set_audio_port_config, add_device_effect,
	    remove_device_effect, get_audio_port_v7, set_device_connected_state_v7;
};
#define TAG(a, b, c, d) (((a) << 24) | ((b) << 16) | ((c) << 8) | (d))
#define AUDIO_FORMAT_PCM_16_BIT 0x1u
#define AUDIO_CHANNEL_OUT_STEREO 0x3u
#define AUDIO_CHANNEL_IN_STEREO 0xCu

/* ---- output: ALSA ---- */
#define RATE 48000
#define CHANNELS 2
#define FRAME_BYTES 4
#define PERIOD 960          /* 20 ms */
#define PERIODS 4
#define CARD_PATH "/dev/snd/pcmC0D0p"

struct uout {
	struct audio_stream_out s;
	int fd;                 /* -1: in standby */
	uint64_t written;       /* frames accepted since open of the stream */
	int64_t clock0_us;      /* pacing: when frame `paced0` should play */
	uint64_t paced0;
	int warned;
};

static int64_t now_us(void) { struct timespec_ t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000000LL + t.tv_nsec / 1000; }

static void mask_set(struct snd_pcm_hw_params *p, int n, unsigned bit) {
	struct snd_mask *m = &p->masks[n - SNDRV_PCM_HW_PARAM_FIRST_MASK];
	memset(m, 0, sizeof *m); m->bits[bit >> 5] |= 1u << (bit & 31);
}
static void interval_set(struct snd_pcm_hw_params *p, int n, unsigned v) {
	struct snd_interval *i = &p->intervals[n - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL];
	i->min = v; i->max = v; i->integer = 1;
}
static void interval_min(struct snd_pcm_hw_params *p, int n, unsigned v) {
	struct snd_interval *i = &p->intervals[n - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL]; i->min = v;
}

static int pcm_open(struct uout *o) {
	int fd = open(CARD_PATH, O_RDWR | O_CLOEXEC);
	if (fd < 0) { if (!o->warned++) LOGW("open %s: errno %d", CARD_PATH, *__errno()); return -1; }
	struct snd_pcm_hw_params p; memset(&p, 0, sizeof p);
	for (int n = SNDRV_PCM_HW_PARAM_FIRST_MASK; n <= SNDRV_PCM_HW_PARAM_LAST_MASK; n++) {
		struct snd_mask *m = &p.masks[n - SNDRV_PCM_HW_PARAM_FIRST_MASK]; m->bits[0] = m->bits[1] = ~0u;
	}
	for (int n = SNDRV_PCM_HW_PARAM_FIRST_INTERVAL; n <= SNDRV_PCM_HW_PARAM_LAST_INTERVAL; n++) {
		struct snd_interval *i = &p.intervals[n - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL]; i->min = 0; i->max = ~0u;
	}
	p.rmask = ~0u; p.info = ~0u;
	mask_set(&p, SNDRV_PCM_HW_PARAM_ACCESS, SNDRV_PCM_ACCESS_RW_INTERLEAVED);
	mask_set(&p, SNDRV_PCM_HW_PARAM_FORMAT, SNDRV_PCM_FORMAT_S16_LE);
	mask_set(&p, SNDRV_PCM_HW_PARAM_SUBFORMAT, SNDRV_PCM_SUBFORMAT_STD);
	interval_set(&p, SNDRV_PCM_HW_PARAM_SAMPLE_BITS, 16);
	interval_set(&p, SNDRV_PCM_HW_PARAM_FRAME_BITS, 32);
	interval_set(&p, SNDRV_PCM_HW_PARAM_CHANNELS, CHANNELS);
	interval_set(&p, SNDRV_PCM_HW_PARAM_RATE, RATE);
	interval_min(&p, SNDRV_PCM_HW_PARAM_PERIOD_SIZE, PERIOD);
	interval_min(&p, SNDRV_PCM_HW_PARAM_PERIODS, 2);
	if (ioctl(fd, SNDRV_PCM_IOCTL_HW_PARAMS, &p) < 0) {
		/* retry with only the essentials (the device decides the buffer) */
		int e = *__errno();
		memset(&p, 0, sizeof p);
		for (int n = SNDRV_PCM_HW_PARAM_FIRST_MASK; n <= SNDRV_PCM_HW_PARAM_LAST_MASK; n++) {
			struct snd_mask *m = &p.masks[n - SNDRV_PCM_HW_PARAM_FIRST_MASK]; m->bits[0] = m->bits[1] = ~0u;
		}
		for (int n = SNDRV_PCM_HW_PARAM_FIRST_INTERVAL; n <= SNDRV_PCM_HW_PARAM_LAST_INTERVAL; n++) {
			struct snd_interval *i = &p.intervals[n - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL]; i->min = 0; i->max = ~0u;
		}
		p.rmask = ~0u; p.info = ~0u;
		mask_set(&p, SNDRV_PCM_HW_PARAM_ACCESS, SNDRV_PCM_ACCESS_RW_INTERLEAVED);
		mask_set(&p, SNDRV_PCM_HW_PARAM_FORMAT, SNDRV_PCM_FORMAT_S16_LE);
		interval_set(&p, SNDRV_PCM_HW_PARAM_CHANNELS, CHANNELS);
		interval_set(&p, SNDRV_PCM_HW_PARAM_RATE, RATE);
		if (ioctl(fd, SNDRV_PCM_IOCTL_HW_PARAMS, &p) < 0) {
			if (!o->warned++) LOGW("HW_PARAMS failed: errno %d then %d", e, *__errno());
			close(fd); return -1;
		}
	}
	if (ioctl(fd, SNDRV_PCM_IOCTL_PREPARE) < 0) { if (!o->warned++) LOGW("PREPARE: errno %d", *__errno()); close(fd); return -1; }
	LOGI("opened %s: 48000 Hz stereo s16, period %u x %u", CARD_PATH,
	     p.intervals[SNDRV_PCM_HW_PARAM_PERIOD_SIZE - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL].min,
	     p.intervals[SNDRV_PCM_HW_PARAM_PERIODS - SNDRV_PCM_HW_PARAM_FIRST_INTERVAL].min);
	o->fd = fd; o->warned = 0;
	o->clock0_us = now_us(); o->paced0 = o->written;
	return 0;
}

static void pcm_close(struct uout *o) { if (o->fd >= 0) { ioctl(o->fd, SNDRV_PCM_IOCTL_DROP); close(o->fd); o->fd = -1; } }

static uint32_t out_get_sample_rate(const struct audio_stream *s) { return RATE; }
static int out_set_sample_rate(struct audio_stream *s, uint32_t r) { return r == RATE ? 0 : -EINVAL; }
static size_t out_get_buffer_size(const struct audio_stream *s) { return PERIOD * FRAME_BYTES; }
static uint32_t out_get_channels(const struct audio_stream *s) { return AUDIO_CHANNEL_OUT_STEREO; }
static uint32_t out_get_format(const struct audio_stream *s) { return AUDIO_FORMAT_PCM_16_BIT; }
static int out_set_format(struct audio_stream *s, uint32_t f) { return f == AUDIO_FORMAT_PCM_16_BIT ? 0 : -EINVAL; }
static int out_standby(struct audio_stream *s) { pcm_close((struct uout *)s); return 0; }
static int out_dump(const struct audio_stream *s, int fd) { return 0; }
static uint32_t out_get_device(const struct audio_stream *s) { return 2; /* SPEAKER */ }
static int out_set_device(struct audio_stream *s, uint32_t d) { return 0; }
static int out_set_parameters(struct audio_stream *s, const char *kv) { return 0; }
static char *out_get_parameters(const struct audio_stream *s, const char *k) { return strdup(""); }
static int out_effect(const struct audio_stream *s, void *e) { return 0; }
static uint32_t out_get_latency(const struct audio_stream_out *s) { return PERIOD * PERIODS * 1000 / RATE + 60; /* + the page's ~60 ms */ }
static int out_set_volume(struct audio_stream_out *s, float l, float r) { return -ENOSYS; }

static ssize_t out_write(struct audio_stream_out *s, const void *buf, size_t bytes) {
	struct uout *o = (struct uout *)s;
	size_t frames = bytes / FRAME_BYTES;
	if (o->fd < 0) pcm_open(o);
	if (o->fd >= 0) {
		const char *p = buf; size_t left = frames;
		for (int tries = 0; left && tries < 4; tries++) {
			struct snd_xferi x = { .result = 0, .buf = (void *)p, .frames = left };
			if (ioctl(o->fd, SNDRV_PCM_IOCTL_WRITEI_FRAMES, &x) < 0) {
				int e = *__errno();
				if (e == EPIPE || e == ESTRPIPE) { ioctl(o->fd, SNDRV_PCM_IOCTL_PREPARE); continue; }
				if (e == EAGAIN) { usleep(2000); continue; }
				LOGW("write: errno %d; reopening", e); pcm_close(o); break;
			}
			left -= x.result; p += x.result * FRAME_BYTES;
		}
	}
	o->written += frames;
	/* Pace to real time whatever the device did (a non-blocking or absent
	 * device must not let the mixer run ahead): stay <= 80 ms ahead. */
	int64_t due = o->clock0_us + (int64_t)((o->written - o->paced0) * 1000000ULL / RATE);
	int64_t ahead = due - now_us();
	if (ahead > 80000) usleep((unsigned)(ahead - 80000));
	else if (ahead < -200000) { o->clock0_us = now_us(); o->paced0 = o->written; }
	return bytes;
}

static int out_get_render_position(const struct audio_stream_out *s, uint32_t *dsp) { *dsp = 0; return -EINVAL; }
static int out_get_next_write_timestamp(const struct audio_stream_out *s, int64_t *t) { *t = 0; return -EINVAL; }
static int out_get_presentation_position(const struct audio_stream_out *s, uint64_t *frames, struct timespec_ *ts) {
	const struct uout *o = (const struct uout *)s;
	long delay = 0;
	if (o->fd >= 0 && ioctl(o->fd, SNDRV_PCM_IOCTL_DELAY, &delay) < 0) delay = 0;
	if (delay < 0) delay = 0;
	uint64_t f = o->written > (uint64_t)delay ? o->written - (uint64_t)delay : 0;
	*frames = f;
	clock_gettime(CLOCK_MONOTONIC, ts);
	return 0;
}

/* ---- input: stub (silence, fake timing), as AOSP's default ---- */
struct uin { struct audio_stream_in s; int64_t last_us; uint32_t rate, mask; };
static uint32_t in_get_sample_rate(const struct audio_stream *s) { return ((const struct uin *)s)->rate; }
static int in_set_sample_rate(struct audio_stream *s, uint32_t r) { ((struct uin *)s)->rate = r; return 0; }
static size_t in_get_buffer_size(const struct audio_stream *s) { const struct uin *i = (const struct uin *)s; return i->rate / 50 * 4; }
static uint32_t in_get_channels(const struct audio_stream *s) { return ((const struct uin *)s)->mask; }
static int in_standby(struct audio_stream *s) { ((struct uin *)s)->last_us = 0; return 0; }
static int in_set_gain(struct audio_stream_in *s, float g) { return 0; }
static ssize_t in_read(struct audio_stream_in *s, void *buf, size_t bytes) {
	struct uin *i = (struct uin *)s;
	int64_t now = now_us(), need = (int64_t)(bytes / 4) * 1000000 / (i->rate ? i->rate : RATE);
	int64_t el = i->last_us ? now - i->last_us : 0, sl = need - el;
	if (sl > 0) usleep((unsigned)sl); else sl = 0;
	i->last_us = now + sl;
	memset(buf, 0, bytes);
	return bytes;
}
static uint32_t in_get_input_frames_lost(struct audio_stream_in *s) { return 0; }

/* ---- device ---- */
static int adev_open_output_stream(struct audio_hw_device *dev, int handle, uint32_t devices, uint32_t flags,
                                   struct audio_config *cfg, struct audio_stream_out **out, const char *address) {
	*out = 0;
	if ((cfg->sample_rate && cfg->sample_rate != RATE) || (cfg->format && cfg->format != AUDIO_FORMAT_PCM_16_BIT) ||
	    (cfg->channel_mask && cfg->channel_mask != AUDIO_CHANNEL_OUT_STEREO)) {
		LOGI("open_output: %u Hz mask %x format %x flags %x: suggesting 48000/stereo/16", cfg->sample_rate, cfg->channel_mask, cfg->format, flags);
		cfg->sample_rate = RATE; cfg->channel_mask = AUDIO_CHANNEL_OUT_STEREO; cfg->format = AUDIO_FORMAT_PCM_16_BIT;
		return -EINVAL;
	}
	struct uout *o = calloc(1, sizeof *o);
	if (!o) return -ENOMEM;
	o->fd = -1;
	o->s.common.get_sample_rate = out_get_sample_rate; o->s.common.set_sample_rate = out_set_sample_rate;
	o->s.common.get_buffer_size = out_get_buffer_size; o->s.common.get_channels = out_get_channels;
	o->s.common.get_format = out_get_format; o->s.common.set_format = out_set_format;
	o->s.common.standby = out_standby; o->s.common.dump = out_dump;
	o->s.common.get_device = out_get_device; o->s.common.set_device = out_set_device;
	o->s.common.set_parameters = out_set_parameters; o->s.common.get_parameters = out_get_parameters;
	o->s.common.add_audio_effect = out_effect; o->s.common.remove_audio_effect = out_effect;
	o->s.get_latency = out_get_latency; o->s.set_volume = out_set_volume; o->s.write = out_write;
	o->s.get_render_position = out_get_render_position; o->s.get_next_write_timestamp = out_get_next_write_timestamp;
	o->s.get_presentation_position = out_get_presentation_position;
	cfg->sample_rate = RATE; cfg->channel_mask = AUDIO_CHANNEL_OUT_STEREO; cfg->format = AUDIO_FORMAT_PCM_16_BIT;
	LOGI("open_output: handle %d devices %x flags %x", handle, devices, flags);
	*out = &o->s;
	return 0;
}
static void adev_close_output_stream(struct audio_hw_device *d, struct audio_stream_out *s) { pcm_close((struct uout *)s); free(s); }
static int adev_open_input_stream(struct audio_hw_device *dev, int handle, uint32_t devices, struct audio_config *cfg,
                                  struct audio_stream_in **in, uint32_t flags, const char *address, int source) {
	struct uin *i = calloc(1, sizeof *i);
	if (!i) return -ENOMEM;
	i->rate = cfg->sample_rate ? cfg->sample_rate : RATE; i->mask = cfg->channel_mask ? cfg->channel_mask : AUDIO_CHANNEL_IN_STEREO;
	if (cfg->format && cfg->format != AUDIO_FORMAT_PCM_16_BIT) { cfg->format = AUDIO_FORMAT_PCM_16_BIT; free(i); return -EINVAL; }
	i->s.common.get_sample_rate = in_get_sample_rate; i->s.common.set_sample_rate = in_set_sample_rate;
	i->s.common.get_buffer_size = in_get_buffer_size; i->s.common.get_channels = in_get_channels;
	i->s.common.get_format = out_get_format; i->s.common.set_format = out_set_format;
	i->s.common.standby = in_standby; i->s.common.dump = out_dump;
	i->s.common.get_device = out_get_device; i->s.common.set_device = out_set_device;
	i->s.common.set_parameters = out_set_parameters; i->s.common.get_parameters = out_get_parameters;
	i->s.common.add_audio_effect = out_effect; i->s.common.remove_audio_effect = out_effect;
	i->s.set_gain = in_set_gain; i->s.read = in_read; i->s.get_input_frames_lost = in_get_input_frames_lost;
	*in = &i->s;
	return 0;
}
static void adev_close_input_stream(struct audio_hw_device *d, struct audio_stream_in *s) { free(s); }
static int adev_init_check(const struct audio_hw_device *d) { return 0; }
static int adev_set_voice_volume(struct audio_hw_device *d, float v) { return -ENOSYS; }
static int adev_set_master_volume(struct audio_hw_device *d, float v) { return -ENOSYS; }
static int adev_get_master_volume(struct audio_hw_device *d, float *v) { return -ENOSYS; }
static int adev_set_master_mute(struct audio_hw_device *d, bool m) { return -ENOSYS; }
static int adev_get_master_mute(struct audio_hw_device *d, bool *m) { return -ENOSYS; }
static int adev_set_mode(struct audio_hw_device *d, int m) { return 0; }
static int adev_set_mic_mute(struct audio_hw_device *d, bool m) { return -ENOSYS; }
static int adev_get_mic_mute(const struct audio_hw_device *d, bool *m) { return -ENOSYS; }
static int adev_set_parameters(struct audio_hw_device *d, const char *kv) { return 0; }
static char *adev_get_parameters(const struct audio_hw_device *d, const char *k) { return strdup(""); }
static size_t adev_get_input_buffer_size(const struct audio_hw_device *d, const struct audio_config *c) {
	return (c->sample_rate ? c->sample_rate : RATE) / 50 * 4;
}
static int adev_dump(const struct audio_hw_device *d, int fd) { return 0; }
static int adev_close(struct hw_device_t *d) { free(d); return 0; }

static int adev_open(const struct hw_module_t *module, const char *name, struct hw_device_t **device) {
	if (strcmp(name, "audio_hw_if") != 0) return -EINVAL;
	struct audio_hw_device *a = calloc(1, sizeof *a);
	if (!a) return -ENOMEM;
	a->common.tag = TAG('H', 'W', 'D', 'T');
	a->common.version = 0x0200; /* AUDIO_DEVICE_API_VERSION_2_0 */
	a->common.module = (struct hw_module_t *)module;
	a->common.close = adev_close;
	a->init_check = adev_init_check; a->set_voice_volume = adev_set_voice_volume;
	a->set_master_volume = adev_set_master_volume; a->get_master_volume = adev_get_master_volume;
	a->set_master_mute = adev_set_master_mute; a->get_master_mute = adev_get_master_mute;
	a->set_mode = adev_set_mode; a->set_mic_mute = adev_set_mic_mute; a->get_mic_mute = adev_get_mic_mute;
	a->set_parameters = adev_set_parameters; a->get_parameters = adev_get_parameters;
	a->get_input_buffer_size = adev_get_input_buffer_size;
	a->open_output_stream = adev_open_output_stream; a->close_output_stream = adev_close_output_stream;
	a->open_input_stream = adev_open_input_stream; a->close_input_stream = adev_close_input_stream;
	a->dump = adev_dump;
	*device = &a->common;
	LOGI("undroid audio HAL opened (output -> %s)", CARD_PATH);
	return 0;
}

static struct hw_module_methods_t methods = { .open = adev_open };
__attribute__((visibility("default"))) struct audio_module HMI = {
	.common = {
		.tag = TAG('H', 'W', 'M', 'T'), .module_api_version = 0x0001, .hal_api_version = 0x0100,
		.id = "audio", .name = "Undroid audio HAL (ALSA -> Web Audio)", .author = "Undroid",
		.methods = &methods,
	},
};
