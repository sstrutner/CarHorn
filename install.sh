#!/usr/bin/env bash
# Idempotent installer for USB OTG Mass Storage Sound Rotator on Raspberry Pi Zero 2 W
# Run as root: sudo ./install.sh

set -euo pipefail

# Configuration - matches our actual Pi Zero 2W setup
BASE_DIR="/home/carhorn"
LIBRARY_DIR="${BASE_DIR}/sounds"
STATE_DIR="/var/lib/pithumb"
IMG_FILE="${BASE_DIR}/usb_gadget/usb_storage.img"
MOUNT_DIR="/mnt/pithumb"
IMG_SIZE_MB=64
SERVICE_NAME="pithumb"
CONFIG_TXT="/boot/firmware/config.txt"
BACKUP_DIR="${BASE_DIR}/usb_gadget/backups"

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
    mkdir -p "${BASE_DIR}" "${LIBRARY_DIR}" "${STATE_DIR}" "${MOUNT_DIR}" "${BACKUP_DIR}"
    chmod 755 "${BASE_DIR}" "${LIBRARY_DIR}" "${STATE_DIR}" "${MOUNT_DIR}"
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

    # Replace any existing dtoverlay=dwc2 line with peripheral mode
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
    echo "options g_mass_storage file=${IMG_FILE} removable=1" > /etc/modprobe.d/g_mass_storage.conf
    log_info "Created /etc/modprobe.d/g_mass_storage.conf"
}

create_usb_image() {
    log_info "Creating ${IMG_SIZE_MB}MB FAT32 loopback image at ${IMG_FILE}..."
    if [[ -f "${IMG_FILE}" ]]; then
        log_info "Image already exists, skipping creation"
        return
    fi

    dd if=/dev/zero of="${IMG_FILE}" bs=1M count="${IMG_SIZE_MB}" status=progress
    mkfs.vfat -F 32 -n PITHUMB "${IMG_FILE}"
    log_info "Created and formatted ${IMG_FILE}"
}

install_service() {
    log_info "Installing systemd service..."
    cat > "/etc/systemd/system/${SERVICE_NAME}.service" <<'EOF'
[Unit]
Description=Pi Thumb USB OTG Mass Storage Sound Rotator
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/python3 /home/carhorn/rotate_sound.py

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable "${SERVICE_NAME}.service"
    log_info "Service ${SERVICE_NAME} installed and enabled"
}

set_permissions() {
    log_info "Setting permissions..."
    chown -R carhorn:carhorn "${BASE_DIR}"
    chmod 755 "${BASE_DIR}/rotate_sound.py"
}

verify_installation() {
    log_info "Verifying installation..."
    echo "  Directories:"
    for d in "${BASE_DIR}" "${LIBRARY_DIR}" "${STATE_DIR}" "${MOUNT_DIR}"; do
        [[ -d "$d" ]] && echo "    $d ✓" || echo "    $d ✗"
    done
    echo "  Files:"
    [[ -f "${BASE_DIR}/rotate_sound.py" ]] && echo "    rotate_sound.py ✓" || echo "    rotate_sound.py ✗"
    [[ -f "${IMG_FILE}" ]] && echo "    usb_storage.img ✓" || echo "    usb_storage.img ✗"
    [[ -f "/etc/systemd/system/${SERVICE_NAME}.service" ]] && echo "    systemd service ✓" || echo "    systemd service ✗"
    grep -q "dtoverlay=dwc2,dr_mode=peripheral" "${CONFIG_TXT}" && echo "    dwc2 peripheral overlay ✓" || echo "    dwc2 peripheral overlay ✗"
}

main() {
    require_root
    log_info "Starting USB OTG Mass Storage Sound Rotator installation..."

    create_directories
    configure_dwc2
    create_usb_image
    install_service
    set_permissions
    verify_installation

    log_info "Installation complete!"
    log_info "Reboot the Pi Zero 2 W to activate the USB gadget:"
    log_info "  sudo reboot"
    log_info ""
    log_info "After reboot, verify with:"
    log_info "  systemctl status ${SERVICE_NAME}"
    log_info "  lsmod | grep g_mass_storage"
    log_info "  dmesg | grep -i mass_storage"
    log_info ""
    log_info "Manual rotation:"
    log_info "  sudo python3 /home/carhorn/rotate_sound.py"
    log_info "  python3 /home/carhorn/rotate_sound.py --status"
}

main "$@"
