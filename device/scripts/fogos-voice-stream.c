// SPDX-License-Identifier: GPL-2.0-only
//
// Hostless ALSA stream for the q6voice VoiceMMode1 frontend.
//
// q6voice only starts the DSP voice path once both the playback and capture
// substreams are open.  The voice audio itself is routed inside the ADSP
// between the vocoder and the AFE ports, so this "dummy" stream only has to
// stay open and prepared for the duration of the call.  Writing samples is
// neither needed nor possible (the frontend has no DMA buffer), which is why
// aplay/arecord cannot be used here.
//
// Usage: fogos-voice-stream R<card>   (playback / receive)
//        fogos-voice-stream T<card>   (capture / transmit)
//
// <card> may be the ALSA card number or its ID (the ${CardId} UCM variable
// expands to the card ID, e.g. MotorolaMotoG34).

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Minimal ALSA ABI declarations so this helper needs no alsa headers. */
typedef struct _snd_pcm snd_pcm_t;

extern int snd_pcm_open(snd_pcm_t **pcm, const char *name, int stream,
			int mode);
extern int snd_pcm_set_params(snd_pcm_t *pcm, int format, int access,
			      unsigned int channels, unsigned int rate,
			      int soft_resample, unsigned int latency);
extern int snd_pcm_prepare(snd_pcm_t *pcm);
extern int snd_pcm_close(snd_pcm_t *pcm);
extern const char *snd_strerror(int errnum);

enum {
	SND_PCM_STREAM_PLAYBACK = 0,
	SND_PCM_STREAM_CAPTURE = 1,
};

enum {
	SND_PCM_FORMAT_S16_LE = 2,
};

enum {
	SND_PCM_ACCESS_RW_INTERLEAVED = 3,
};

enum {
	SND_PCM_NONBLOCK = 1,
};

static volatile sig_atomic_t got_signal;

static void handle_signal(int signum)
{
	got_signal = signum;
}

static int resolve_card(const char *card)
{
	char line[256];
	FILE *f;
	int num;

	if (strspn(card, "0123456789") == strlen(card))
		return atoi(card);

	f = fopen("/proc/asound/cards", "r");
	if (!f)
		return -1;

	while (fgets(line, sizeof(line), f)) {
		char id[128];
		char *p = strchr(line, '[');

		if (!p || sscanf(p, "[%127[^]]", id) != 1)
			continue;
		if (strcmp(id, card) != 0)
			continue;
		if (sscanf(line, " %d", &num) == 1) {
			fclose(f);
			return num;
		}
	}

	fclose(f);
	return -1;
}

static int find_voice_device(int card, char dir)
{
	char path[128];
	char line[256];
	int dev;

	for (dev = 0; dev < 64; dev++) {
		FILE *f;

		snprintf(path, sizeof(path),
			 "/proc/asound/card%d/pcm%d%c/info", card, dev, dir);
		f = fopen(path, "r");
		if (!f)
			continue;
		while (fgets(line, sizeof(line), f)) {
			if (strncmp(line, "id: ", 4) == 0 &&
			    strncmp(line + 4, "VoiceMMode1", 11) == 0) {
				fclose(f);
				return dev;
			}
		}
		fclose(f);
	}

	return -1;
}

int main(int argc, char **argv)
{
	struct sigaction sa;
	snd_pcm_t *pcm = NULL;
	const char *instance;
	char dir;
	const char *card_name;
	char pcm_name[64];
	int card, dev, rc;

	if (argc != 2) {
		fprintf(stderr, "usage: %s R<card>|T<card>\n", argv[0]);
		return 2;
	}

	instance = argv[1];
	dir = instance[0];
	card_name = instance + 1;

	if (dir == 'R') {
		/* playback / receive */
	} else if (dir == 'T') {
		/* capture / transmit */
	} else {
		fprintf(stderr, "fogos-voice-stream: invalid instance '%s'\n",
			instance);
		return 2;
	}

	card = resolve_card(card_name);
	if (card < 0) {
		fprintf(stderr, "fogos-voice-stream: card '%s' not found\n",
			card_name);
		return 1;
	}

	dev = find_voice_device(card, dir == 'R' ? 'p' : 'c');
	if (dev < 0) {
		fprintf(stderr,
			"fogos-voice-stream: VoiceMMode1 PCM not found on card %d\n",
			card);
		return 1;
	}

	snprintf(pcm_name, sizeof(pcm_name), "hw:%d,%d", card, dev);

	rc = snd_pcm_open(&pcm, pcm_name,
			  dir == 'R' ? SND_PCM_STREAM_PLAYBACK
				     : SND_PCM_STREAM_CAPTURE,
			  SND_PCM_NONBLOCK);
	if (rc < 0) {
		fprintf(stderr, "fogos-voice-stream: open %s failed: %s\n",
			pcm_name, snd_strerror(rc));
		return 1;
	}

	rc = snd_pcm_set_params(pcm, SND_PCM_FORMAT_S16_LE,
				SND_PCM_ACCESS_RW_INTERLEAVED, 1, 8000, 0,
				500000);
	if (rc < 0) {
		fprintf(stderr,
			"fogos-voice-stream: set_params %s failed: %s\n",
			pcm_name, snd_strerror(rc));
		snd_pcm_close(pcm);
		return 1;
	}

	rc = snd_pcm_prepare(pcm);
	if (rc < 0) {
		fprintf(stderr, "fogos-voice-stream: prepare %s failed: %s\n",
			pcm_name, snd_strerror(rc));
		snd_pcm_close(pcm);
		return 1;
	}

	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = handle_signal;
	sigaction(SIGTERM, &sa, NULL);
	sigaction(SIGINT, &sa, NULL);
	sigaction(SIGHUP, &sa, NULL);

	fprintf(stderr, "fogos-voice-stream: holding %s open\n", pcm_name);
	while (!got_signal)
		pause();

	snd_pcm_close(pcm);
	return 0;
}
