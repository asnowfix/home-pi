#!/bin/sh
# Launch Chromium in kiosk mode. The start page comes from the command line,
# else from KIOSK_URL in /etc/homepi/kiosk.conf.
CONF=/etc/homepi/kiosk.conf
if [ "$#" -eq 0 ] && [ -r "$CONF" ]; then
    # shellcheck disable=SC1090
    . "$CONF"
    set -- "$KIOSK_URL"
fi
exec chromium \
  --kiosk \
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
