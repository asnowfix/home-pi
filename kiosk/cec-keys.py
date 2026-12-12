#!/usr/bin/env python3
"""Turn HDMI-CEC remote keys into keyboard events (uinput).

Runs cec-client as a playback device, reads the "user control pressed" frames the
TV sends, and emits Linux key events through /dev/uinput, so that the compositor
and the browser see an ordinary keyboard. Needs root (or access to /dev/uinput).

The TV keeps forwarding keys only while this device stays the active source and
answers its polls, so the active source is re-announced regularly, and cec-client
is restarted when the bus has been silent for too long (the TV normally talks every
~15 seconds).
"""
import fcntl
import os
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
LONG_PRESS = 0.7          # holding OK this long sends Escape (Back) instead of Enter

# Linux input event codes
KEY_ESC, KEY_ENTER, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_HOME = 1, 28, 103, 108, 105, 106, 102
KEY_PLAYPAUSE = 164

# CEC user control code -> Linux key. Stop is the Back key: the LG remote keeps its own Back
# (and does not send it over CEC).
KEYMAP = {
    0x00: KEY_ENTER,   # Select: Enter on a short press, Escape on a long one (handled in main)
    0x01: KEY_UP,
    0x02: KEY_DOWN,
    0x03: KEY_LEFT,
    0x04: KEY_RIGHT,
    0x09: KEY_HOME,    # Root menu
    0x0D: KEY_ESC,     # Exit
    0x45: KEY_ESC,     # Stop
    0x44: KEY_PLAYPAUSE,  # Play
    0x46: KEY_PLAYPAUSE,  # Pause
}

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
        for code in set(KEYMAP.values()):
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


def start_cec():
    proc = subprocess.Popen(
        ["cec-client", "-d", "12", "-t", "p", CEC_DEVICE],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1,
    )
    announce(proc)
    return proc


def announce(proc):
    try:
        proc.stdin.write("as\n")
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

    select_since = None    # when OK went down, while it is held and undecided
    select_fired = False   # a long press already sent Escape
    select_last = 0.0

    def tap(code):
        keyboard.emit(code, 1)
        keyboard.emit(code, 0)

    def finish_select():
        # OK is decided on release: a short press is Enter, a long press was Escape already.
        nonlocal select_since
        if select_since is not None and not select_fired:
            tap(KEY_ENTER)
            log("OK short -> Enter")
        select_since = None

    while running:
        ready, _, _ = select.select([proc.stdout], [], [], 0.2)
        now = time.time()
        if ready:
            line = proc.stdout.readline()
            if not line:
                log("cec-client exited, restarting")
                release()
                time.sleep(2)
                proc = start_cec()
                last_traffic = last_announce = time.time()
                continue
            if ">>" in line or "<<" in line:
                last_traffic = now
            match = PRESS.search(line)
            if match:
                cec_code = int(match.group(1), 16)
                key = KEYMAP.get(cec_code)
                if cec_code == 0x00:
                    if select_since is None:
                        select_since, select_fired = now, False
                    select_last = now
                elif key is None:
                    log("unmapped CEC key 0x%02x" % cec_code)
                else:
                    if held != key:
                        release()
                        keyboard.emit(key, 1)
                        held = key
                        log("CEC 0x%02x -> key %d" % (cec_code, key))
                    last_press = now
            elif RELEASE.search(line):
                release()
                finish_select()
        if held is not None and now - last_press > RELEASE_AFTER:
            release()
        if select_since is not None:
            if not select_fired and now - select_since >= LONG_PRESS:
                tap(KEY_ESC)
                select_fired = True
                log("OK long -> Escape")
            elif now - select_last > RELEASE_AFTER:
                finish_select()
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
