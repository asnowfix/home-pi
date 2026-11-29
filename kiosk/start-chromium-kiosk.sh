#!/bin/sh
# Launch Chromium in kiosk mode. The start page comes from the command line,
# else from KIOSK_URL in /etc/homepi/kiosk.conf.
CONF=/etc/homepi/kiosk.conf
if [ "$#" -eq 0 ] && [ -r "$CONF" ]; then
    # shellcheck disable=SC1090
    . "$CONF"
    set -- "$KIOSK_URL"
fi

# Pi 3 and older only have a GLES 2.0 driver; Chromium's GPU process then fails to
# create its context and the window stays blank. Fall back to software rendering there.
GPU_FLAG=""
MODEL=$(tr -d '\0' < /proc/device-tree/model 2>/dev/null)
case "$MODEL" in
    "Raspberry Pi Zero"*|"Raspberry Pi 2"*|"Raspberry Pi 3"*|"Raspberry Pi Model"*|"Raspberry Pi Compute Module 3"*)
        GPU_FLAG="--disable-gpu" ;;
esac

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
