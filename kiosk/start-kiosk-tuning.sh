#!/bin/sh
# Apply the hardware profile at session start: display mode (now), HDMI audio (in the
# background, once PipeWire is up). Run from the labwc autostart before Chromium.
PROFILE=/usr/local/lib/homepi-kiosk/profile.sh
# shellcheck disable=SC1090
[ -r "$PROFILE" ] && . "$PROFILE"

# Display mode (now: Chromium starts right after)
/usr/local/bin/homepi-kiosk-mode

# Audio: HDMI output as default sink, unmuted, at KIOSK_VOLUME (in the background: PipeWire may
# still be starting)
/usr/local/bin/homepi-kiosk-audio &
