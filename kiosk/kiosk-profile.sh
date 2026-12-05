# Sourced by the kiosk scripts (not executed). Hardware adaptation layer:
# per-model defaults first, then per-device overrides from /etc/homepi/kiosk.conf.
#
# Settings (all optional except KIOSK_URL, KIOSK_USER):
#   KIOSK_URL     page opened by Chromium
#   KIOSK_USER    account LightDM logs in automatically
#   KIOSK_GPU     on|off   Chromium GPU rasterisation        (default: off on Pi 3 and older, else on)
#   KIOSK_MODE    WxH@Hz   display mode, e.g. 1280x720@60     (default: 1280x720@60 on Pi 3 and older, else the display's preferred mode)
#   KIOSK_AUDIO   hdmi|auto  hdmi makes the HDMI output the default sink (default: hdmi)
#   KIOSK_VOLUME  0.0-1.0  output volume, applied at session start (default: untouched)
#   KIOSK_USER_AGENT       browser identity (default: a smart TV one for youtube.com/tv, else Chromium's own)

KIOSK_CONF=/etc/homepi/kiosk.conf

KIOSK_GPU=on
KIOSK_MODE=
KIOSK_AUDIO=hdmi
KIOSK_VOLUME=
KIOSK_USER_AGENT=

KIOSK_MODEL=$(cat /proc/device-tree/model 2>/dev/null | tr -d '\0')
case "$KIOSK_MODEL" in
    # Pi 3 and older: GLES 2.0 only (Chromium's GPU process cannot start, window stays
    # blank) and too slow to render 1080p in software.
    "Raspberry Pi Zero"*|"Raspberry Pi 2"*|"Raspberry Pi 3"*|"Raspberry Pi Model"*|"Raspberry Pi Compute Module 3"*)
        KIOSK_GPU=off
        KIOSK_MODE=1280x720@60 ;;
esac

# shellcheck disable=SC1090
[ -r "$KIOSK_CONF" ] && . "$KIOSK_CONF"

# youtube.com/tv is the light interface for TVs; other browsers are redirected to the desktop site.
case "$KIOSK_URL" in
    *youtube.com/tv*)
        [ -n "$KIOSK_USER_AGENT" ] || KIOSK_USER_AGENT="Mozilla/5.0 (SMART-TV; LINUX; Tizen 6.0) AppleWebKit/537.36 (KHTML, like Gecko) 76.0.3809.146/6.0 TV Safari/537.36" ;;
esac
