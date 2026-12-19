# CarHorn

**Tesla Custom Lock Chime USB Gadget for Raspberry Pi Zero 2 W**

This project turns a Raspberry Pi Zero 2 W into a USB Mass Storage gadget that serves a rotating sequence of custom lock chime sounds (`LockChime.wav`) to a Tesla vehicle via the USB OTG data port.

## Quick Start

### Hardware Requirements
- Raspberry Pi Zero 2 W
- USB OTG cable (micro-USB data port, NOT PWR IN)
- microSD card with Raspberry Pi OS Bookworm/Trixie (32-bit or 64-bit)
- Raspberry Pi 5 (optional, for testing simulation)

### Installation on Pi Zero 2 W

```bash
# 1. Clone or copy project to Pi Zero
git clone <your-repo> /opt/tesla-chime
cd /opt/tesla-chime

# 2. Run installer (requires sudo)
sudo ./install.sh

# 3. Reboot to activate USB gadget
sudo reboot
```

### Deploy from WSL (Windows)

```bash
# From WSL, with Pi Zero on Wi-Fi
./deploy.sh <pi-zero-ip> [pi-user] [--restart-service]
```

### Test with Raspberry Pi 5 (Car Simulation)

```bash
# On Pi 5, with Pi Zero connected via USB OTG
./pi5_sim_cycle.sh [--loop N] [--verify-only]
```

## Project Structure

```
CarHorn/
├── chime_rotator.py       # Core Python service (sequential rotation, LockChime.wav)
├── install.sh             # Idempotent Pi Zero installer (fixes dwc2 peripheral mode)
├── deploy.sh              # WSL -> Pi Zero deployment
├── pi5_sim_cycle.sh       # Pi 5 car simulation test
├── tesla-chime.service    # Systemd service unit
├── config.yaml            # Configuration
├── README.md              # This file
└── lock_library/          # Your custom audio files (add .wav/.mp3/.flac)
```

## How It Works

1. **Boot**: Pi Zero loads `dwc2` overlay in **peripheral mode** (`dr_mode=peripheral`), `g_mass_storage` gadget attaches `usb_drive.img`
2. **Service**: `tesla-chime.service` runs early boot, rotates to next track via `chime_rotator.py --advance`
3. **Rotation**: Reads `lock_library/`, picks next track after `state.json` index (sequential)
4. **Transcode**: Converts to Tesla-compliant PCM WAV (<1MB, <5s, 44.1kHz, 16-bit mono)
5. **Write**: Atomically writes `LockChime.wav` to FAT32 loopback image
6. **Persist**: Updates `state.json` with crash-safe fsync
7. **Expose**: Tesla reads `LockChime.wav` from USB mass storage device

## Configuration

### Audio Requirements (Tesla)
- **Filename**: `LockChime.wav` (exact, case-sensitive, at root of USB)
- **Format**: Uncompressed PCM WAV (not renamed MP3/M4A)
- **Size**: < 1,000,000 bytes (enforced: < 950,000)
- **Duration**: < 5 seconds (enforced: < 4.8s)
- **Specs**: 44.1 kHz, 16-bit, mono

### Customizing Library
Add audio files to `lock_library/`:
```bash
scp my_chime.wav pi@pi-zero:/opt/tesla-chime/lock_library/
```
Files are sorted lexicographically (case-insensitive). Naming convention:
```
01_classic.wav
02_modern.wav
03_retro.wav
```

### State Persistence
- Location: `/var/lib/tesla-chime/state.json`
- Tracks: `last_filename` and `last_index`
- Crash-safe: temp file → flush → fsync → atomic replace → dir fsync

### Critical Boot Configuration
The `dwc2` overlay **must** use `dr_mode=peripheral` for USB gadget mode:
```
dtoverlay=dwc2,dr_mode=peripheral
```
Without `dr_mode=peripheral`, dwc2 runs as a USB host controller and `g_mass_storage` will report "couldn't find an available UDC".

## Commands

### On Pi Zero (SSH)

```bash
# Check service status
systemctl status tesla-chime.service

# View logs
journalctl -u tesla-chime.service -f

# Manual rotation (advance to next track)
python3 /opt/tesla-chime/chime_rotator.py --advance

# Show current state and track list
python3 /opt/tesla-chime/chime_rotator.py --status

# Reset to first track
python3 /opt/tesla-chime/chime_rotator.py --reset

# Validate all library tracks
python3 /opt/tesla-chime/chime_rotator.py --validate-library

# Check gadget attachment
lsmod | grep g_mass_storage
dmesg -T | grep -i mass_storage
```

### On Pi 5 (Test Simulation)

```bash
# Single verification cycle
./pi5_sim_cycle.sh

# 5 consecutive cycles (power cycle Pi Zero between each)
./pi5_sim_cycle.sh --loop 5

# Verify format only, no audio playback
./pi5_sim_cycle.sh --verify-only

# Wait longer for slow boot
./pi5_sim_cycle.sh --wait 60
```

### From WSL (Deploy)

```bash
# Deploy and restart service
./deploy.sh 192.168.1.42 --restart-service

# Deploy only (no service restart)
./deploy.sh pi-zero.local

# Dry run (show what would copy)
./deploy.sh 192.168.1.42 --dry-run
```

## Verification Checklist

### Pi Zero Boot Verification
```bash
# 1. Config overlay (must show dr_mode=peripheral)
grep dtoverlay=dwc2 /boot/firmware/config.txt

# 2. Modules loaded
lsmod | grep -E "dwc2|libcomposite|g_mass_storage"

# 3. Service ran
systemctl status tesla-chime.service
journalctl -u tesla-chime.service --no-pager

# 4. Image exists and formatted
file /var/lib/tesla-chime/usb_drive.img
# Should show: DOS/MBR boot sector, FAT32

# 5. State file
cat /var/lib/tesla-chime/state.json
```

### USB Gadget Verification
```bash
# On Pi Zero - check gadget attached
dmesg -T | grep -i "g_mass_storage"

# On Pi 5 (or Linux host) - when Pi Zero connected
lsblk -dpno NAME,TRAN,SIZE,LABEL | grep usb
# Should show device with TRAN=usb, LABEL=TESLA_CHIME

# Mount and verify
sudo mount -o ro /dev/sdX /mnt/test
ls -lh /mnt/test/LockChime.wav
file /mnt/test/LockChime.wav
# Should show: RIFF, WAVE audio, 44100 Hz, mono, 16-bit
sudo umount /mnt/test
```

### Audio Format Verification
```bash
# Detailed WAV inspection
python3 -c "
import wave
with wave.open('/mnt/test/LockChime.wav', 'rb') as wf:
    print(f'Channels: {wf.getnchannels()}')
    print(f'Sample rate: {wf.getframerate()}')
    print(f'Sample width: {wf.getsampwidth()*8} bits')
    print(f'Frames: {wf.getnframes()}')
    print(f'Duration: {wf.getnframes()/wf.getframerate():.3f}s')
    print(f'Size: {wf.getnframes()*wf.getnchannels()*wf.getsampwidth()} bytes')
"
```

### Sequential Rotation Test
```bash
# On Pi Zero - check current state
python3 /opt/tesla-chime/chime_rotator.py --status

# Simulate boot cycle (advance track)
python3 /opt/tesla-chime/chime_rotator.py --advance

# Verify state advanced
python3 /opt/tesla-chime/chime_rotator.py --status

# On Pi 5 - run multi-cycle test
./pi5_sim_cycle.sh --loop 3
# Power cycle Pi Zero between each cycle
```

## Troubleshooting

### Gadget not appearing on host
```bash
# Check dwc2 loaded in peripheral mode
dmesg | grep dwc2
# Should NOT show "new USB bus registered" (that's host mode)

# Check gadget module
modprobe g_mass_storage file=/var/lib/tesla-chime/usb_drive.img removable=1 ro=1 stall=0
dmesg -T | tail -20
```

### Physical Connection Checklist
- Cable connected to Pi Zero's **USB/OTG data port** (NOT the PWR IN port)
- Cable must be **data-capable** (not charge-only)
- Pi Zero must be powered on (LED lit)

### Service fails
```bash
journalctl -u tesla-chime.service -xe
# Common: missing ffmpeg, permissions, mount point busy
```

### Audio not playing on Tesla
- Verify file is at **root** of USB (not in subfolder)
- Verify filename is exactly `LockChime.wav`
- Verify format: 44.1kHz, 16-bit, mono, <1MB, <5s
- Tesla caches on mount - must power cycle or re-attach to hear new sound

## Adding Custom Sounds

```bash
# 1. Prepare audio (any format ffmpeg supports)
# 2. Copy to library
scp custom_chime.mp3 pi@pi-zero:/opt/tesla-chime/lock_library/

# 3. Validate it will transcode correctly
ssh pi@pi-zero "python3 /opt/tesla-chime/chime_rotator.py --validate-library"

# 4. Next boot/service restart will pick it up in sort order
```

## License

MIT License - See LICENSE file for details.
