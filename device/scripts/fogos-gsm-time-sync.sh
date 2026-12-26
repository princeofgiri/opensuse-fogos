#!/bin/sh
# Synchronize system clock (and timezone offset if mismatched) from GSM/LTE
# NITZ network time via QMI NAS without requiring any mobile data connection.
set -eu

WAIT_MODE=0
if [ "${1:-}" = "--wait" ]; then
    WAIT_MODE=1
fi

ntp_is_synchronized() {
    command -v chronyc >/dev/null 2>&1 || return 1
    chronyc tracking 2>/dev/null | grep -qE '^Leap status[[:space:]]*:[[:space:]]*Normal$'
}

if ntp_is_synchronized; then
    exit 0
fi

command -v qmicli >/dev/null 2>&1 || exit 0

RETRIES=1
if [ "$WAIT_MODE" -eq 1 ]; then
    RETRIES=15
fi

OUT=""
i=0
while [ "$i" -lt "$RETRIES" ]; do
    OUT="$(qmicli --device-open-proxy -d qrtr://0 --nas-get-network-time 2>/dev/null || true)"
    if echo "$OUT" | grep -q "3GPP Date:" && echo "$OUT" | grep -q "3GPP Time:"; then
        break
    fi
    i=$((i + 1))
    [ "$i" -lt "$RETRIES" ] && sleep 3
done

NET_DATE="$(printf '%s\n' "$OUT" | sed -n "s/.*3GPP Date:[[:space:]]*'\([0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}\)'.*/\1/p" | head -n1)"
NET_TIME="$(printf '%s\n' "$OUT" | sed -n "s/.*3GPP Time:[[:space:]]*'\([0-9]\{2\}:[0-9]\{2\}:[0-9]\{2\}\)'.*/\1/p" | head -n1)"
NET_TZ_MIN="$(printf '%s\n' "$OUT" | sed -n "s/.*3GPP Timezone Offset:[[:space:]]*'\(-\{0,1\}[0-9][0-9]*\)'.*/\1/p" | head -n1)"

if [ -z "$NET_DATE" ] || [ -z "$NET_TIME" ]; then
    exit 0
fi

YEAR="${NET_DATE%%-*}"
if [ "$YEAR" -lt 2024 ] 2>/dev/null; then
    exit 0
fi

GSM_EPOCH="$(date -u -d "${NET_DATE} ${NET_TIME}" +%s 2>/dev/null || true)"
[ -n "$GSM_EPOCH" ] || exit 0

SYS_EPOCH="$(date -u +%s)"
DIFF=$((GSM_EPOCH - SYS_EPOCH))
[ "$DIFF" -lt 0 ] && DIFF=$((-DIFF))

if [ "$DIFF" -ge 2 ]; then
    date -u -s "${NET_DATE} ${NET_TIME}" >/dev/null
    printf 'Synced UTC clock to %s %s from GSM/LTE NITZ (delta=%ss)\n' "${NET_DATE}" "${NET_TIME}" "${DIFF}"
fi

# Update timezone only when current local offset differs from NITZ offset,
# so explicit zones like Asia/Jakarta (+0700) are preserved.
if [ -n "$NET_TZ_MIN" ] && [ $((NET_TZ_MIN % 60)) -eq 0 ] 2>/dev/null; then
    CUR_Z="$(date +%z)"
    SIGN=1
    case "$CUR_Z" in
        -*) SIGN=-1 ;;
    esac
    HH="${CUR_Z#[+-]}"
    MM="${HH#??}"
    HH="${HH%??}"
    HH="${HH#0}"
    MM="${MM#0}"
    CUR_MIN=$((SIGN * (${HH:-0} * 60 + ${MM:-0})))
    if [ "$CUR_MIN" -ne "$NET_TZ_MIN" ] && command -v timedatectl >/dev/null 2>&1; then
        OFF_HR=$((NET_TZ_MIN / 60))
        if [ "$OFF_HR" -eq 0 ]; then
            TARGET_TZ="UTC"
        elif [ "$OFF_HR" -gt 0 ]; then
            TARGET_TZ="Etc/GMT-${OFF_HR}"
        else
            TARGET_TZ="Etc/GMT+$((-OFF_HR))"
        fi
        timedatectl set-timezone "$TARGET_TZ" 2>/dev/null || true
    fi
fi
