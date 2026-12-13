#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# Hostless ALSA stream for the q6voice VoiceMMode1 frontend.
#
# q6voice only starts the DSP voice path once both the playback and capture
# substreams are open.  Voice audio itself is routed inside the ADSP between
# the vocoder and the AFE ports, so this stream just needs to stay open.
#
# Usage: fogos-voice-stream R<card>   (playback / receive)
#        fogos-voice-stream T<card>   (capture / transmit)
#
# <card> may be the ALSA card number or its ID (the ${CardId} UCM variable
# expands to the card ID, e.g. MotorolaMotoG34).

set -eu

instance="${1:?usage: $0 R<card>|T<card>}"
mode=$(printf '%s' "$instance" | cut -c1)
card=$(printf '%s' "$instance" | cut -c2-)

case "$mode" in
R)
	pcm_dir=p
	tool=aplay
	endpoint=/dev/zero
	;;
T)
	pcm_dir=c
	tool=arecord
	endpoint=/dev/null
	;;
*)
	echo "fogos-voice-stream: invalid instance '$instance'" >&2
	exit 2
	;;
esac

case "$card" in
*[!0-9]*)
	card_num=$(sed -n "s/^ *\([0-9][0-9]*\) \[$card *\].*/\1/p" /proc/asound/cards | head -n 1)
	if [ -z "$card_num" ]; then
		echo "fogos-voice-stream: card '$card' not found" >&2
		exit 1
	fi
	card=$card_num
	;;
esac

device=""
for info in /proc/asound/card"$card"/pcm*"$pcm_dir"/info; do
	[ -r "$info" ] || continue
	if grep -q '^id: VoiceMMode1' "$info"; then
		pcm=${info%/info}
		pcm=${pcm##*/pcm}
		device=${pcm%"$pcm_dir"}
		break
	fi
done

if [ -z "$device" ]; then
	echo "fogos-voice-stream: VoiceMMode1 PCM not found on card $card" >&2
	exit 1
fi

exec "$tool" -q -D "hw:$card,$device" -f S16_LE -r 8000 -c 1 -t raw "$endpoint"
