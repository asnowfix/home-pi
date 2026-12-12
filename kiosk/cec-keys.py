#!/usr/bin/env python3
"""Turn HDMI-CEC remote keys into keyboard events (uinput).

Runs cec-client as a playback device, reads the "user control pressed" frames the
TV sends, and emits Linux key events through /dev/uinput, so that the compositor
and the browser see an ordinary keyboard. Needs root (or access to /dev/uinput).

The TV keeps forwarding keys only while this device stays the active source and
answers its polls, so the active source is re-announced regularly, and cec-client
is restarted when the bus has been silent for too long (the TV normally talks every
~15 seconds).

When the TV goes to standby (it broadcasts Standby) the video is paused, the screen is switched off, and
nothing is sent to the TV meanwhile (announcing the active source would wake it). The
screen comes back, with KIOSK_MODE and the HDMI audio output selected again, when the TV reports
being on or on the first remote key. KIOSK_USER, from /etc/homepi/kiosk.conf, is the
account that owns the Wayland session.

Remote keys and their CEC codes are documented in /etc/homepi/kiosk.conf.
"""
import fcntl
import os
import pwd
import re
import select
import signal
import struct
import subprocess
import sys
import time

CEC_DEVICE = os.environ.get("CEC_DEVICE", "/dev/cec0")
UINPUT = "/dev/uinput"
SILENCE_LIMIT = 90        # seconds without any CEC traffic before restarting cec-client
ANNOUNCE_EVERY = 60       # seconds between active-source announcements
RELEASE_AFTER = 0.8       # seconds without a repeat before a held key is released

# Linux input event codes
KEY_ESC, KEY_ENTER, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_HOME = 1, 28, 103, 108, 105, 106, 102
KEY_PLAYPAUSE = 164
KEY_REWIND, KEY_FASTFORWARD = 168, 208
KEY_F24 = 194   # sent for CEC keys without a mapping, so they still count as activity (idle timer)

# CEC user control code -> Linux key. Stop is the Back key: the LG remote keeps its own Back
# (and does not send it over CEC).
KEYMAP = {
    0x00: KEY_ENTER,   # Select (OK)
    0x01: KEY_UP,
    0x02: KEY_DOWN,
    0x03: KEY_LEFT,
    0x04: KEY_RIGHT,
    0x09: KEY_HOME,    # Root menu
    0x0D: KEY_ESC,     # Exit
    0x45: KEY_ESC,     # Stop
    0x44: KEY_PLAYPAUSE,  # Play
    0x46: KEY_PLAYPAUSE,  # Pause
    0x48: KEY_REWIND,       # Rewind
    0x49: KEY_FASTFORWARD,  # Fast forward
    0x4B: KEY_FASTFORWARD,  # Forward (the LG remote's >> key)
    0x4C: KEY_REWIND,       # Backward (the LG remote's << key)
}

KIOSK_USER = os.environ.get("KIOSK_USER", "")        # owner of the Wayland session (from kiosk.conf)
POLL_EVERY = 5            # seconds between TV power polls while the TV is in standby

STANDBY = re.compile(r">> [0-9a-f]f:36")              # the TV broadcasts Standby when switched off
POWER = re.compile(r"power status: (\w+)")
PRESS = re.compile(r">> [0-9a-f]4:44:([0-9a-f]{2})")
RELEASE = re.compile(r">> [0-9a-f]4:45(?![:0-9a-f])")

EV_SYN, EV_KEY = 0, 1
UI_SET_EVBIT = 0x40045564
UI_SET_KEYBIT = 0x40045565
UI_DEV_SETUP = 0x405C5503
UI_DEV_CREATE = 0x5501
UI_DEV_DESTROY = 0x5502


def log(message):
    print(time.strftime("%H:%M:%S"), message, flush=True)


class Keyboard:
    def __init__(self):
        self.fd = os.open(UINPUT, os.O_WRONLY | os.O_NONBLOCK)
        fcntl.ioctl(self.fd, UI_SET_EVBIT, EV_KEY)
        for code in set(KEYMAP.values()) | {KEY_F24}:
            fcntl.ioctl(self.fd, UI_SET_KEYBIT, code)
        name = b"homepi CEC remote".ljust(80, b"\0")
        fcntl.ioctl(self.fd, UI_DEV_SETUP, struct.pack("HHHH80sI", 6, 0x1209, 0xCEC0, 1, name, 0))
        fcntl.ioctl(self.fd, UI_DEV_CREATE)
        time.sleep(0.5)  # let the compositor notice the new device

    def emit(self, code, value):
        now = time.time()
        sec, usec = int(now), int((now % 1) * 1e6)
        for event in ((EV_KEY, code, value), (EV_SYN, 0, 0)):
            os.write(self.fd, struct.pack("llHHi", sec, usec, *event))

    def close(self):
        fcntl.ioctl(self.fd, UI_DEV_DESTROY)
        os.close(self.fd)


def start_cec(announce_source=True):
    proc = subprocess.Popen(
        ["cec-client", "-d", "12", "-t", "p", CEC_DEVICE],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1,
    )
    if announce_source:
        announce(proc)
    return proc


def announce(proc):
    try:
        proc.stdin.write("as\n")
        proc.stdin.flush()
    except (BrokenPipeError, ValueError):
        pass


def session_command(command):
    """Command line that runs `command` inside the kiosk user's Wayland session, or None."""
    try:
        runtime = "/run/user/%d" % pwd.getpwnam(KIOSK_USER).pw_uid
        display = sorted(n for n in os.listdir(runtime) if re.fullmatch(r"wayland-\d+", n))[0]
    except (KeyError, OSError, IndexError):
        log("no Wayland session for KIOSK_USER=%r, left as is" % KIOSK_USER)
        return None
    return ["runuser", "-u", KIOSK_USER, "--", "env", "XDG_RUNTIME_DIR=" + runtime,
            "DBUS_SESSION_BUS_ADDRESS=unix:path=" + runtime + "/bus",
            "WAYLAND_DISPLAY=" + display] + command


def screen(on):
    """Switch the HDMI output on or off."""
    command = session_command(["wlopm", "--on" if on else "--off", "*"])
    if command:
        subprocess.run(command, timeout=10, check=False)


def pause_video():
    """Pause the video in the browser when the TV goes to standby, so that nothing keeps streaming."""
    command = session_command(["/usr/local/bin/homepi-kiosk-pause"])
    if command:
        subprocess.run(command, timeout=10, check=False)


def mode():
    """After standby the output can come back at the TV's preferred mode: apply KIOSK_MODE again."""
    command = session_command(["/usr/local/bin/homepi-kiosk-mode", "--retry"])
    if command:
        subprocess.Popen(command)   # retries for up to ~30 s: do not block the key loop


def audio():
    """After standby the HDMI audio output is gone: restart WirePlumber and select it again."""
    command = session_command(["/usr/local/bin/homepi-kiosk-audio", "--restart"])
    if command:
        subprocess.Popen(command)   # can take up to ~30 s: do not block the key loop


def poll_power(proc):
    try:
        proc.stdin.write("pow 0\n")
        proc.stdin.flush()
    except (BrokenPipeError, ValueError):
        pass


def main():
    keyboard = Keyboard()
    held = None            # Linux key code currently down
    last_press = 0.0
    proc = start_cec()
    last_traffic = last_announce = time.time()
    running = True

    def stop(*_):
        nonlocal running
        running = False
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    log("bridge started")

    def release():
        nonlocal held
        if held is not None:
            keyboard.emit(held, 0)
            held = None

    standby = False        # the TV is in standby: screen off, nothing is sent to it
    last_poll = 0.0

    def wake(reason):
        nonlocal standby, last_announce, last_traffic
        standby = False
        screen(True)
        mode()
        audio()
        announce(proc)
        last_announce = last_traffic = time.time()
        log("%s -> screen on" % reason)

    def tap(code):
        keyboard.emit(code, 1)
        keyboard.emit(code, 0)

    while running:
        ready, _, _ = select.select([proc.stdout], [], [], 0.2)
        now = time.time()
        if ready:
            line = proc.stdout.readline()
            if not line:
                log("cec-client exited, restarting")
                release()
                time.sleep(2)
                proc = start_cec(announce_source=not standby)
                last_traffic = last_announce = time.time()
                continue
            if ">>" in line or "<<" in line:
                last_traffic = now
            if STANDBY.search(line) and not standby:
                standby = True
                release()
                pause_video()
                screen(False)
                last_poll = now
                log("TV standby -> video paused, screen off")
            power = POWER.search(line)
            if standby and power and power.group(1) == "on":
                wake("TV on")
            match = PRESS.search(line)
            if match and standby:
                wake("remote key")
            if match:
                cec_code = int(match.group(1), 16)
                key = KEYMAP.get(cec_code)
                if key is None:
                    tap(KEY_F24)
                    log("unmapped CEC key 0x%02x -> activity only" % cec_code)
                else:
                    if held != key:
                        release()
                        keyboard.emit(key, 1)
                        held = key
                        log("CEC 0x%02x -> key %d" % (cec_code, key))
                    last_press = now
            elif RELEASE.search(line):
                release()
        if held is not None and now - last_press > RELEASE_AFTER:
            release()
        if standby:
            # Announcing the active source would switch the TV back on, and silence is normal
            # while it is off: only ask for its power status.
            if now - last_poll > POLL_EVERY:
                poll_power(proc)
                last_poll = now
            last_traffic = last_announce = now
            continue
        if now - last_announce > ANNOUNCE_EVERY:
            announce(proc)
            last_announce = now
        if now - last_traffic > SILENCE_LIMIT:
            log("no CEC traffic for %d s, restarting cec-client" % SILENCE_LIMIT)
            release()
            proc.terminate()
            try:
                proc.wait(5)
            except subprocess.TimeoutExpired:
                proc.kill()
            proc = start_cec()
            last_traffic = last_announce = time.time()

    release()
    proc.terminate()
    keyboard.close()
    log("bridge stopped")
    return 0


if __name__ == "__main__":
    sys.exit(main())
