#!/usr/bin/env bash
# Raspberry Pi 5 "Car Simulation" Test Helper
# Run on Raspberry Pi 5 while Pi Zero 2 W is connected via USB OTG
# Simulates vehicle USB port: detect gadget, mount, verify LockChime.wav, unmount

set -euo pipefail

MOUNT_POINT="/mnt/pi_zero_test"
LOG_FILE="/var/log/pi5_tesla_sim.log"
EXPECTED_LABEL="TESLA_CHIME"
AUDIO_PLAYER="aplay"  # or ffplay, paplay

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $*" | tee -a "${LOG_FILE}"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*" | tee -a "${LOG_FILE}"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*" | tee -a "${LOG_FILE}"; }
log_step() { echo -e "${BLUE}[STEP]${NC} $*" | tee -a "${LOG_FILE}"; }

usage() {
    cat <<EOF
Usage: $0 [OPTIONS]

Pi 5 Car Simulation Test Helper for CarHorn project.

Options:
  --wait N         Wait up to N seconds for gadget to appear (default: 30)
  --mount-point D  Mount point directory (default: /mnt/pi_zero_test)
  --no-audio       Skip audio playback test
  --verify-only    Only verify file exists and is valid, don't play
  --loop N         Run N consecutive connect/verify/disconnect cycles
  --help           Show this help

Examples:
  $0                      # Single test cycle
  $0 --loop 5             # Run 5 cycles (power cycle Pi Zero between each)
  $0 --verify-only        # Just verify file format
  $0 --wait 60            # Wait longer for slow boot
EOF
}

# Parse arguments
WAIT_SECONDS=30
NO_AUDIO=false
VERIFY_ONLY=false
LOOP_COUNT=1

while [[ $# -gt 0 ]]; do
    case $1 in
        --wait)
            WAIT_SECONDS="$2"
            shift 2
            ;;
        --mount-point)
            MOUNT_POINT="$2"
            shift 2
            ;;
        --no-audio)
            NO_AUDIO=true
            shift
            ;;
        --verify-only)
            VERIFY_ONLY=true
            shift
            ;;
        --loop)
            LOOP_COUNT="$2"
            shift 2
            ;;
        --help)
            usage
            exit 0
            ;;
        *)
            log_error "Unknown option: $1"
            usage
            exit 1
            ;;
    esac
done

# Ensure mount point exists
mkdir -p "${MOUNT_POINT}"

# Check for required tools
for cmd in lsblk mount umount file aplay; do
    if ! command -v "$cmd" &>/dev/null; then
        log_error "Required command not found: $cmd"
        exit 1
    fi
done

wait_for_gadget() {
    local timeout="$1"
    local dev_path=""

    log_step "Waiting for USB gadget device (timeout: ${timeout}s)..."
    for ((i=1; i<=timeout; i++)); do
        # Look for USB mass storage gadget by transport type
        dev_path=$(lsblk -dpno NAME,TRAN 2>/dev/null | awk '$2=="usb" {print $1}' | tail -n 1 || true)
        if [[ -n "${dev_path}" ]] && [[ -b "${dev_path}" ]]; then
            echo "${dev_path}"
            return 0
        fi
        sleep 1
    done
    return 1
}

verify_wav_format() {
    local wav_file="$1"
    local errors=0

    log_step "Verifying WAV format: ${wav_file}"

    # Check file exists and is readable
    if [[ ! -f "${wav_file}" ]]; then
        log_error "File does not exist: ${wav_file}"
        return 1
    fi

    # Check file size
    local size
    size=$(stat -c%s "${wav_file}")
    log_info "  File size: ${size} bytes"
    if [[ ${size} -ge 1000000 ]]; then
        log_error "  File size >= 1,000,000 bytes (Tesla limit)"
        ((errors++))
    fi

    # Check file type
    local ftype
    ftype=$(file -b "${wav_file}")
    log_info "  File type: ${ftype}"
    if [[ ! "${ftype}" =~ WAVE.*audio.*16.*bit.*44100.*mono ]]; then
        log_warn "  Format may not be 44.1kHz 16-bit mono PCM"
    fi

    # Check WAV header with Python for precise validation
    python3 -c "
import wave, sys
try:
    with wave.open('${wav_file}', 'rb') as wf:
        ch = wf.getnchannels()
        rate = wf.getframerate()
        width = wf.getsampwidth()
        frames = wf.getnframes()
        dur = frames / float(rate) if rate else 0
        print(f'  Channels: {ch}')
        print(f'  Sample rate: {rate} Hz')
        print(f'  Sample width: {width*8} bits')
        print(f'  Frames: {frames}')
        print(f'  Duration: {dur:.3f} s')
        if ch != 1:
            print('  ERROR: Not mono', file=sys.stderr); sys.exit(1)
        if rate != 44100:
            print('  ERROR: Not 44.1kHz', file=sys.stderr); sys.exit(1)
        if width != 2:
            print('  ERROR: Not 16-bit', file=sys.stderr); sys.exit(1)
        if dur > 5.0:
            print('  ERROR: Duration > 5s', file=sys.stderr); sys.exit(1)
except Exception as e:
    print(f'  ERROR reading WAV: {e}', file=sys.stderr)
    sys.exit(1)
" 2>&1 | tee -a "${LOG_FILE}" || ((errors++))

    return ${errors}
}

play_audio() {
    local wav_file="$1"
    log_step "Playing audio: ${wav_file}"
    if command -v "${AUDIO_PLAYER}" &>/dev/null; then
        "${AUDIO_PLAYER}" "${wav_file}" 2>&1 | tee -a "${LOG_FILE}" || log_warn "Audio playback failed or not supported"
    else
        log_warn "Audio player '${AUDIO_PLAYER}' not found, skipping playback"
    fi
}

run_cycle() {
    local cycle_num="$1"
    log_info "=== Starting simulation cycle ${cycle_num} ==="

    # Wait for gadget
    local dev_path
    if ! dev_path=$(wait_for_gadget "${WAIT_SECONDS}"); then
        log_error "No USB gadget detected within ${WAIT_SECONDS} seconds"
        log_error "Check: Pi Zero booted? USB OTG cable connected? dwc2 loaded?"
        log_error "Run on Pi Zero: lsmod | grep g_mass_storage && dmesg -T | tail -20"
        return 1
    fi
    log_info "Detected gadget at ${dev_path}"

    # Verify it's our device by label
    local label
    label=$(lsblk -no LABEL "${dev_path}" 2>/dev/null || echo "")
    log_info "Device label: ${label}"
    if [[ "${label}" != "${EXPECTED_LABEL}" ]]; then
        log_warn "Label mismatch (expected '${EXPECTED_LABEL}', got '${label}'), continuing anyway..."
    fi

    # Mount read-only
    log_step "Mounting ${dev_path} read-only at ${MOUNT_POINT}"
    if ! mount -o ro "${dev_path}" "${MOUNT_POINT}"; then
        log_error "Mount failed"
        return 1
    fi

    # Verify LockChime.wav exists at root
    local chime_file="${MOUNT_POINT}/LockChime.wav"
    if [[ ! -f "${chime_file}" ]]; then
        log_error "LockChime.wav not found at root of mounted device"
        ls -la "${MOUNT_POINT}/" | tee -a "${LOG_FILE}"
        umount "${MOUNT_POINT}" || true
        return 1
    fi

    log_info "Found LockChime.wav at root ✓"

    # Verify format
    if ! verify_wav_format "${chime_file}"; then
        log_error "WAV format verification failed"
        umount "${MOUNT_POINT}" || true
        return 1
    fi

    log_info "WAV format verification passed ✓"

    # Play audio if requested
    if [[ "${NO_AUDIO}" == "false" && "${VERIFY_ONLY}" == "false" ]]; then
        play_audio "${chime_file}"
    fi

    # Unmount cleanly
    log_step "Unmounting ${MOUNT_POINT}"
    if ! umount "${MOUNT_POINT}"; then
        log_error "Unmount failed"
        return 1
    fi

    log_info "=== Cycle ${cycle_num} complete ==="
    echo ""
    return 0
}

# Main execution
log_info "Pi 5 Car Simulation Test Helper started"
log_info "Mount point: ${MOUNT_POINT}, Wait timeout: ${WAIT_SECONDS}s, Loops: ${LOOP_COUNT}"

for ((cycle=1; cycle<=LOOP_COUNT; cycle++)); do
    if ! run_cycle "${cycle}"; then
        log_error "Cycle ${cycle} failed"
        exit 1
    fi

    if [[ ${cycle} -lt ${LOOP_COUNT} ]]; then
        log_info "Power cycle the Pi Zero 2 W now (unplug/replug USB or reboot Pi Zero)"
        log_info "Waiting 5 seconds before next cycle..."
        sleep 5
    fi
done

log_info "All ${LOOP_COUNT} cycle(s) completed successfully!"
log_info "Check ${LOG_FILE} for detailed log"