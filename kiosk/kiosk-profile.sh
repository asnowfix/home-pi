# Sourced by the kiosk scripts (not executed). Hardware adaptation layer:
# per-model defaults first, then per-device overrides from /etc/homepi/kiosk.conf.
#
# Settings (all optional except KIOSK_URL, KIOSK_USER):
#   KIOSK_URL     page opened by Chromium
#   KIOSK_USER    account LightDM logs in automatically
#   KIOSK_GPU     on|off   Chromium GPU rasterisation        (default: on)
#   KIOSK_H264    on|off   YouTube sends H.264 only, for hardware decoding
#                          (default: on for YouTube URLs on Pi 3 and older, else off)
#   KIOSK_CEC     on|off   TV remote keys (HDMI-CEC) as keyboard input: arrows, OK, Stop=Back, Play/Pause (default: off)
#   KIOSK_MODE    WxH@Hz   display mode, e.g. 1280x720@60     (default: 1280x720@60 on Pi 3 and older, else the display's preferred mode)
#   KIOSK_AUDIO   hdmi|analog|auto  output made the default sink: hdmi, the 3.5 mm jack, or none (default: hdmi)
#   KIOSK_VOLUME  0.0-1.0  output volume, applied at session start (default: untouched)
#   KIOSK_USER_AGENT       browser identity (default: a smart TV one for youtube.com/tv, else Chromium's own)

KIOSK_CONF=/etc/homepi/kiosk.conf

KIOSK_GPU=on
KIOSK_MODE=
KIOSK_AUDIO=hdmi
KIOSK_VOLUME=
KIOSK_USER_AGENT=
KIOSK_H264=
KIOSK_CEC=off
KIOSK_LOW_POWER=

KIOSK_MODEL=$(cat /proc/device-tree/model 2>/dev/null | tr -d '\0')
case "$KIOSK_MODEL" in
    # Pi 3 and older: too slow to decode VP9/AV1 in software, and short of memory at 1080p.
    # The GPU stays on: hardware video decoding needs it. Chromium logs ES 3.0 context
    # errors (the GPU is GLES 2.0 only) and carries on. If the window stays blank,
    # set KIOSK_GPU=off in kiosk.conf.
    "Raspberry Pi Zero"*|"Raspberry Pi 2"*|"Raspberry Pi 3"*|"Raspberry Pi Model"*|"Raspberry Pi Compute Module 3"*)
        KIOSK_LOW_POWER=yes
        KIOSK_MODE=1280x720@60 ;;
esac

# shellcheck disable=SC1090
[ -r "$KIOSK_CONF" ] && . "$KIOSK_CONF"

if [ -z "$KIOSK_H264" ]; then
    KIOSK_H264=off
    case "$KIOSK_LOW_POWER:$KIOSK_URL" in
        yes:*youtube.com*) KIOSK_H264=on ;;
    esac
fi

# youtube.com/tv is the light interface for TVs; other browsers are redirected to the desktop site.
case "$KIOSK_URL" in
    *youtube.com/tv*)
        [ -n "$KIOSK_USER_AGENT" ] || KIOSK_USER_AGENT="Mozilla/5.0 (SMART-TV; LINUX; Tizen 6.0) AppleWebKit/537.36 (KHTML, like Gecko) 76.0.3809.146/6.0 TV Safari/537.36" ;;
esac
