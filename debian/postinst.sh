#!/bin/bash
set -e

MAESTRAL_VENV="/opt/maestral-venv"
RCLONE_USER="${SUDO_USER:-$(getent passwd 1000 | cut -d: -f1)}"
GDRIVE_LOCAL="/data/GoogleDrive"
RCLONE_MIN_VERSION="1.65"
PROFILE_FILE="/etc/homepi/profile"

# Profile: "kiosk" (default) or "nas". Order: $HOMEPI_PROFILE, then /etc/homepi/profile,
# then an existing NAS install (so upgrades do not flip a running NAS), else kiosk.
# Install as NAS:  sudo env HOMEPI_PROFILE=nas apt install ./homepi-server_*.deb
detect_profile() {
    if [ -n "$HOMEPI_PROFILE" ]; then
        echo "$HOMEPI_PROFILE"
    elif [ -r "$PROFILE_FILE" ]; then
        tr -d '[:space:]' < "$PROFILE_FILE"
    elif [ -L /usr/local/bin/maestral ] || [ -d "$GDRIVE_LOCAL" ] \
            || systemctl is-enabled --quiet rclone-watch-gdrive.service 2>/dev/null; then
        echo nas
    else
        echo kiosk
    fi
}

# Common to every profile
common_setup() {
    # Ensure en_US.UTF-8 locale is generated and set as system default
    if ! grep -q "^en_US.UTF-8" /etc/locale.gen 2>/dev/null; then
        echo "en_US.UTF-8 UTF-8" >> /etc/locale.gen
    fi
    locale-gen en_US.UTF-8
    update-locale LANG=en_US.UTF-8

    maintenance_setup
}

# Daily reboot between 02:00 and 06:00; after a reboot, weekly apt upgrade and homepi-server update.
# deb-systemd-helper keeps a timer disabled by the administrator disabled across upgrades.
maintenance_setup() {
    for timer in homepi-reboot.timer homepi-upgrade.timer homepi-self-update.timer; do
        deb-systemd-helper unmask "$timer" >/dev/null || true
        if deb-systemd-helper --quiet was-enabled "$timer"; then
            deb-systemd-helper enable "$timer" >/dev/null || true
        else
            deb-systemd-helper update-state "$timer" >/dev/null || true
        fi
    done
    systemctl daemon-reload || true
    # Start the reboot timer only: starting the others now would run apt right away,
    # during this installation. They start at the next boot.
    if systemctl is-enabled --quiet homepi-reboot.timer 2>/dev/null; then
        systemctl restart homepi-reboot.timer || true
    fi
}

# Kiosk profile: Chromium kiosk files are already shipped; the URL is per device.
kiosk_setup() {
    echo "homepi-server: kiosk profile."
    echo "Configure the kiosk with:  sudo homepi-kiosk-setup <url> [autologin-user]"

    # TV remote keys over HDMI-CEC: enabled as a service, runs only when KIOSK_CEC=on
    # (sudo homepi-kiosk-setup --cec on). The condition in the unit skips it otherwise.
    systemctl daemon-reload || true
    systemctl enable homepi-cec-keys.service 2>/dev/null || true
    systemctl restart homepi-cec-keys.service 2>/dev/null || true
}

# NAS profile: USB automount, Maestral (Dropbox), rclone (Google Drive)
nas_setup() {
    # Create log file with appropriate permissions
    touch /var/log/usb-automount.log
    chmod 644 /var/log/usb-automount.log

    # Create /media directory if it doesn't exist
    mkdir -p /media

    # Activate the USB automount udev rule (shipped outside /etc/udev so kiosks do not get it)
    install -m 644 /usr/share/homepi/nas/99-usb-automount.rules /etc/udev/rules.d/99-usb-automount.rules
    echo "Reloading udev rules..."
    udevadm control --reload-rules
    udevadm trigger

    echo "homepi-server: USB automount configured."
    echo "USB devices will now automatically mount to /media/<label> when plugged in."
    echo "Check /var/log/usb-automount.log for mount/unmount activity."

    # Install Maestral Dropbox client
    echo ""
    echo "Installing Maestral Dropbox client..."

    # Create virtual environment for Maestral
    if [ ! -d "$MAESTRAL_VENV" ]; then
        echo "Creating Python virtual environment at $MAESTRAL_VENV..."
        python3 -m venv "$MAESTRAL_VENV"
    fi

    # Install/upgrade Maestral (without GUI to avoid PyQt6 build issues on Pi)
    echo "Installing Maestral package..."
    if ! "$MAESTRAL_VENV/bin/python3" -m pip install --upgrade pip; then
        echo "ERROR: Failed to upgrade pip" >&2
        exit 1
    fi

    if ! "$MAESTRAL_VENV/bin/python3" -m pip install --upgrade maestral; then
        echo "ERROR: Failed to install Maestral" >&2
        exit 1
    fi

    # Create symlink to make maestral command available system-wide
    if [ -e /usr/local/bin/maestral ] && [ ! -L /usr/local/bin/maestral ]; then
        echo "WARNING: /usr/local/bin/maestral exists and is not a symlink" >&2
        echo "WARNING: It will be replaced with a symlink to the packaged version" >&2
    fi
    ln -sf "$MAESTRAL_VENV/bin/maestral" /usr/local/bin/maestral

    echo ""
    echo "Maestral installed successfully!"
    echo "To set up Dropbox sync, run: maestral auth link"
    echo "To start syncing: maestral start"
    echo "For more commands: maestral --help"

    # Auto-start Maestral for whitelisted users that have a config
    MAESTRAL_USERS="/etc/homepi/maestral-users"
    if [ -f "$MAESTRAL_USERS" ]; then
        echo ""
        echo "Configuring Maestral auto-start for whitelisted users..."
        while IFS= read -r user || [ -n "$user" ]; do
            # Skip comments and blank lines
            user=$(echo "$user" | sed 's/#.*//' | xargs)
            [ -z "$user" ] && continue

            # Resolve home directory
            user_home=$(eval echo "~$user" 2>/dev/null)
            if [ ! -d "$user_home" ]; then
                echo "WARNING: User '$user' has no home directory, skipping" >&2
                continue
            fi

            # Only start if user has a Maestral config
            if [ -f "$user_home/.config/maestral/maestral.ini" ]; then
                echo "Enabling maestral@${user}.service"
                systemctl enable "maestral@${user}.service"
                systemctl start "maestral@${user}.service" || true
            else
                echo "Skipping $user — no Maestral config found at $user_home/.config/maestral/maestral.ini"
                echo "  Run 'maestral auth link' as $user first, then 'sudo systemctl enable --now maestral@${user}'"
            fi
        done < "$MAESTRAL_USERS"
    fi

    # Install rclone via official installer (apt rclone on Bookworm is 1.60 — too old for bisync)
    # inotify-tools and curl are declared as package dependencies and installed by apt beforehand.
    # Use `rclone --version` (always exits 0) instead of `rclone version --check` (exits non-zero
    # when up to date and outputs a beta URL line that breaks the awk version extraction).
    RCLONE_VER=$(rclone --version 2>/dev/null | awk 'NR==1{gsub(/^v/,"",$2); print $2}')
    if command -v rclone >/dev/null && [ -n "$RCLONE_VER" ] && dpkg --compare-versions "$RCLONE_VER" ge "$RCLONE_MIN_VERSION" 2>/dev/null; then
        echo "rclone v${RCLONE_VER} already installed — skipping."
    else
        echo "Installing rclone from official installer..."
        curl https://rclone.org/install.sh | bash || true
    fi

    # Raise inotify watch limit
    if ! grep -q "fs.inotify.max_user_watches" /etc/sysctl.conf; then
        echo "fs.inotify.max_user_watches=524288" >> /etc/sysctl.conf
        sysctl -p
    fi

    # Create sync directory and log file
    mkdir -p "$GDRIVE_LOCAL"
    chown "${RCLONE_USER}:${RCLONE_USER}" "$GDRIVE_LOCAL"
    touch /var/log/rclone-sync.log
    chmod 644 /var/log/rclone-sync.log

    # Substitute user placeholder in shipped service files and enable (do not start)
    sed -i "s/@@RCLONE_USER@@/${RCLONE_USER}/g" /etc/systemd/system/rclone-watch-gdrive.service
    sed -i "s/@@RCLONE_USER@@/${RCLONE_USER}/g" /etc/systemd/system/rclone-pull-gdrive.service
    systemctl daemon-reload
    systemctl enable rclone-watch-gdrive.service
    systemctl enable rclone-pull-gdrive.timer
    # On a package upgrade, restart what prerm stopped
    if [ -n "$PREVIOUS_VERSION" ]; then
        systemctl start rclone-watch-gdrive.service rclone-pull-gdrive.timer || true
    fi

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo " Google Drive sync is installed but NOT yet started."
    echo " This Pi has no browser — authentication is done via another"
    echo " device. Run the setup wizard to complete configuration:"
    echo ""
    echo "   sudo homepi-gdrive-setup"
    echo ""
    echo " Safe to re-run at any time if something goes wrong."
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}

# Check if the script is being run during package installation
if [ "$1" = "configure" ]; then
    PREVIOUS_VERSION="$2"
    PROFILE="$(detect_profile)"
    case "$PROFILE" in
        kiosk|nas) ;;
        *) echo "ERROR: unknown profile '$PROFILE' (expected kiosk or nas)" >&2; exit 1 ;;
    esac
    mkdir -p /etc/homepi
    echo "$PROFILE" > "$PROFILE_FILE"

    common_setup
    "${PROFILE}_setup"
fi

# Exit successfully
exit 0
