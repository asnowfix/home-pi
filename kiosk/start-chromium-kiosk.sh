#!/bin/sh
# Launch Chromium in kiosk mode. The start page comes from the command line,
# else from KIOSK_URL (see kiosk-profile.sh for all settings).
PROFILE=/usr/local/lib/homepi-kiosk/profile.sh
# shellcheck disable=SC1090
[ -r "$PROFILE" ] && . "$PROFILE"

[ "$#" -eq 0 ] && [ -n "$KIOSK_URL" ] && set -- "$KIOSK_URL"

[ -n "$KIOSK_USER_AGENT" ] && set -- "--user-agent=$KIOSK_USER_AGENT" "$@"

H264_EXTENSION=/usr/share/homepi/h264-only
[ "$KIOSK_H264" = "on" ] && set -- "--load-extension=$H264_EXTENSION" "$@"

GPU_FLAG=""
[ "$KIOSK_GPU" = "off" ] && GPU_FLAG="--disable-gpu"

exec chromium \
  ${GPU_FLAG:+"$GPU_FLAG"} \
  --kiosk \
  --password-store=basic \
  --noerrdialogs \
  --disable-infobars \
  --no-first-run \
  --disable-translate \
  --disable-session-crashed-bubble \
  --overscroll-history-navigation=0 \
  --enable-virtual-keyboard \
  --disable-pinch \
  --enable-touch-drag-drop \
  --touch-events=enabled \
  --no-pings \
  --autoplay-policy=no-user-gesture-required \
  "$@"
