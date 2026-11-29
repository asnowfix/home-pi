#!/bin/sh
# Turn the display off after 5 minutes without input, back on at the next input.
# Needs the Wayland session environment, which the compositor's autostart provides.
XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export XDG_RUNTIME_DIR
exec swayidle -w \
    timeout 300 'wlopm --off "*"' \
    resume 'wlopm --on "*"'
