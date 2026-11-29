#!/bin/sh
# Apply the hardware profile at session start: display mode (now), HDMI audio (in the
# background, once PipeWire is up). Run from the labwc autostart before Chromium.
PROFILE=/usr/local/lib/homepi-kiosk/profile.sh
# shellcheck disable=SC1090
[ -r "$PROFILE" ] && . "$PROFILE"

# Display mode
if [ -n "$KIOSK_MODE" ] && command -v wlr-randr >/dev/null 2>&1; then
    OUTPUT=$(wlr-randr | awk '/^[^ ]/ {print $1; exit}')
    [ -n "$OUTPUT" ] && wlr-randr --output "$OUTPUT" --mode "$KIOSK_MODE"
fi

# Audio: make the HDMI sink the default (the analog jack otherwise wins on some Pis),
# unmute it and set the volume. PipeWire may still be starting, so retry for a while.
if [ "$KIOSK_AUDIO" = "hdmi" ] && command -v wpctl >/dev/null 2>&1; then
    (
        i=0
        while [ "$i" -lt 30 ]; do
            SINK=$(wpctl status 2>/dev/null | sed -n '/Sinks:/,/Sources:/p' | grep -i hdmi | grep -oE '[0-9]+\.' | head -n 1 | tr -d .)
            [ -n "$SINK" ] && break
            i=$((i + 1)); sleep 1
        done
        if [ -n "$SINK" ]; then
            wpctl set-default "$SINK"
            wpctl set-mute "$SINK" 0
            [ -n "$KIOSK_VOLUME" ] && wpctl set-volume "$SINK" "$KIOSK_VOLUME"
        fi
    ) &
fi
