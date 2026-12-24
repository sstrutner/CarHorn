#!/usr/bin/env bash
# Idempotent installer for Tesla Lock Chime USB Gadget on Raspberry Pi Zero 2 W
# Run as root: sudo ./install.sh
#
# The audio library (lock_library/) lives on the USB mass storage image itself.
# New sounds can be added by plugging the Pi Zero into any computer and dragging
# WAV files into the lock_library/ folder on the TESLA_CHIME drive — no SSH needed.

set -euo pipefail

# Configuration - Tesla Lock Chime USB Gadget
BASE_DIR="/opt/tesla-chime"
STATE_DIR="/var/lib/tesla-chime"
IMG_FILE="${STATE_DIR}/usb_drive.img"
MOUNT_DIR="/mnt/tesla_usb"
IMG_SIZE_MB=45000
LIBRARY_ON_IMAGE="${MOUNT_DIR}/lock_library"
SERVICE_NAME="tesla-chime"
CONFIG_TXT="/boot/firmware/config.txt"
BACKUP_DIR="${BASE_DIR}/backups"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

require_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root (use sudo)"
        exit 1
    fi
}

create_directories() {
    log_info "Creating directories..."
    mkdir -p "${BASE_DIR}" "${STATE_DIR}" "${MOUNT_DIR}" "${BACKUP_DIR}"
    chmod 755 "${BASE_DIR}" "${STATE_DIR}" "${MOUNT_DIR}"
}

configure_dwc2() {
    log_info "Configuring dwc2 overlay in ${CONFIG_TXT} for USB device (peripheral) mode..."
    if [[ ! -f "${CONFIG_TXT}" ]]; then
        log_error "${CONFIG_TXT} not found. Are you on Raspberry Pi OS?"
        exit 1
    fi

    # Backup config.txt once
    if [[ ! -f "${BACKUP_DIR}/config.txt.bak" ]]; then
        cp "${CONFIG_TXT}" "${BACKUP_DIR}/config.txt.bak"
        log_info "Backed up ${CONFIG_TXT} to ${BACKUP_DIR}/config.txt.bak"
    fi

    # Replace any existing dtoverlay=dwc2 line with peripheral mode (CRITICAL for USB gadget)
    if grep -q "^dtoverlay=dwc2" "${CONFIG_TXT}"; then
        sed -i 's/^dtoverlay=dwc2.*/dtoverlay=dwc2,dr_mode=peripheral/' "${CONFIG_TXT}"
        log_info "Updated dwc2 overlay to dr_mode=peripheral in ${CONFIG_TXT}"
    else
        if grep -q "^\[all\]" "${CONFIG_TXT}"; then
            sed -i '/^\[all\]/a dtoverlay=dwc2,dr_mode=peripheral' "${CONFIG_TXT}"
        else
            echo -e "\n[all]\ndtoverlay=dwc2,dr_mode=peripheral" >> "${CONFIG_TXT}"
        fi
        log_info "Added dtoverlay=dwc2,dr_mode=peripheral to ${CONFIG_TXT}"
    fi

    # Create modprobe options for g_mass_storage
    echo "options g_mass_storage file=${IMG_FILE} removable=1 ro=1 stall=0" > /etc/modprobe.d/g_mass_storage.conf
    log_info "Created /etc/modprobe.d/g_mass_storage.conf"
}

create_usb_image() {
    log_info "Creating ${IMG_SIZE_MB}MB FAT32 loopback image at ${IMG_FILE}..."
    if [[ -f "${IMG_FILE}" ]]; then
        log_info "Image already exists, skipping creation"
        return
    fi

    # Use truncate for fast sparse file creation, then format with mkfs.vfat
    log_info "Truncating image to ${IMG_SIZE_MB}MB (sparse)..."
    truncate -s "${IMG_SIZE_MB}M" "${IMG_FILE}"
    log_info "Formatting as FAT32 with label TESLA_CHIME..."
    mkfs.vfat -F 32 -n "TESLA_CHIME" "${IMG_FILE}"
    log_info "Created and formatted ${IMG_FILE}"
}

seed_library() {
    log_info "Setting up lock_library on USB image..."
    # Mount the image to create lock_library directory
    mkdir -p "${MOUNT_DIR}"
    mount -o loop "${IMG_FILE}" "${MOUNT_DIR}"
    mkdir -p "${LIBRARY_ON_IMAGE}"
    # Seed with test tones if library is empty
    if [[ -z "$(ls -A "${LIBRARY_ON_IMAGE}" 2>/dev/null)" ]]; then
        log_info "Generating test tones using ffmpeg..."
        for i in 1 2 3; do
            freq=$((440 * (2 ** (i - 1))))
            outfile="${LIBRARY_ON_IMAGE}/lock_chime_${i}_${freq}Hz.wav"
            ffmpeg -y -f lavfi -i "sine=frequency=${freq}:duration=2" \
                -ac 1 -ar 44100 -c:a pcm_s16le "${outfile}" -loglevel error
            log_info "Created ${outfile}"
        done
    else
        log_info "Library already contains files, skipping seed"
    fi
    umount "${MOUNT_DIR}"
    log_info "USB image library ready at ${LIBRARY_ON_IMAGE}"
}

install_service() {
    log_info "Installing systemd service..."
    cat > "/etc/systemd/system/${SERVICE_NAME}.service" <<'EOF'
[Unit]
Description=Tesla Lock Chime USB Gadget Rotator
Documentation=man:chime_rotator(1)
After=local-fs.target
Before=sysinit.target
DefaultDependencies=no

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/python3 /opt/tesla-chime/chime_rotator.py --advance
ExecStop=/bin/bash -c 'modprobe -r g_mass_storage || true'
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=sysinit.target
EOF

    systemctl daemon-reload
    systemctl enable "${SERVICE_NAME}.service"
    log_info "Service ${SERVICE_NAME} installed and enabled"
}

set_permissions() {
    log_info "Setting permissions..."
    chown -R root:root "${BASE_DIR}"
    chmod 755 "${BASE_DIR}/chime_rotator.py"
}

verify_installation() {
    log_info "Verifying installation..."
    echo "  Directories:"
    for d in "${BASE_DIR}" "${STATE_DIR}" "${MOUNT_DIR}"; do
        [[ -d "$d" ]] && echo "    $d ✓" || echo "    $d ✗"
    done
    echo "  Files:"
    [[ -f "${BASE_DIR}/chime_rotator.py" ]] && echo "    chime_rotator.py ✓" || echo "    chime_rotator.py ✗"
    [[ -f "${IMG_FILE}" ]] && echo "    usb_drive.img ✓ ($(du -h "${IMG_FILE}" | cut -f1))" || echo "    usb_drive.img ✗"
    [[ -f "/etc/systemd/system/${SERVICE_NAME}.service" ]] && echo "    systemd service ✓" || echo "    systemd service ✗"
    grep -q "dtoverlay=dwc2,dr_mode=peripheral" "${CONFIG_TXT}" && echo "    dwc2 peripheral overlay ✓" || echo "    dwc2 peripheral overlay ✗"
}

main() {
    require_root
    log_info "Starting Tesla Lock Chime USB Gadget installation..."
    log_info "USB image size: ${IMG_SIZE_MB} MB (~$((${IMG_SIZE_MB} / 1024)) GB)"
    log_info "Audio library: on USB image at lock_library/"

    create_directories
    configure_dwc2
    create_usb_image
    seed_library
    install_service
    set_permissions
    verify_installation

    log_info "Installation complete!"
    log_info "Reboot the Pi Zero 2 W to activate the USB gadget:"
    log_info "  sudo reboot"
    log_info ""
    log_info "After reboot, verify with:"
    log_info "  systemctl status ${SERVICE_NAME}"
    log_info "  journalctl -u ${SERVICE_NAME}"
    log_info "  lsmod | grep g_mass_storage"
    log_info "  dmesg | grep -i mass_storage"
    log_info ""
    log_info "To add new sounds: plug Pi Zero into computer, drag WAVs into"
    log_info "  lock_library/ on the TESLA_CHIME drive, then unplug."
    log_info ""
    log_info "Manual CLI usage:"
    log_info "  python3 /opt/tesla-chime/chime_rotator.py --status"
    log_info "  python3 /opt/tesla-chime/chime_rotator.py --advance"
    log_info "  python3 /opt/tesla-chime/chime_rotator.py --reset"
    log_info "  python3 /opt/tesla-chime/chime_rotator.py --validate-library"
}

main "$@"
