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

### Deploy Audio Library from Pi 5

**Method 1 — Drag & Drop (recommended):**
Plug the Pi Zero into any computer via the USB OTG data port. It appears as a USB drive named `TESLA_CHIME`. Open it, drag WAV files into `lock_library/`, then unplug.

**Method 2 — SSH copy (Pi Zero must not be connected to car):**
```bash
# Copy WAVs to Pi Zero, then mount image and place them in lock_library/
scp /path/to/*.wav carhorn@192.168.1.115:/tmp/
ssh carhorn@192.168.1.115 "echo horny | sudo -S mkdir -p /mnt/tesla_usb && echo horny | sudo -S mount -o loop /var/lib/tesla-chime/usb_drive.img /mnt/tesla_usb && echo horny | sudo -S cp /tmp/*.wav /mnt/tesla_usb/lock_library/ && echo horny | sudo -S umount /mnt/tesla_usb"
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
└── lock_library/          # Lives on USB image (TESLA_CHIME drive), not in repo
```

## Sound Library

### StarCraft Unit Quotations

The `lock_library/` can be populated with StarCraft unit quotation audio files extracted from the [StarCraft Wiki](https://starcraft.fandom.com/wiki/StarCraft_unit_quotations). The review workflow is:

1. **Download/extract** StarCraft quotes from the Fandom wiki (.ogg files)
2. **Convert** to Tesla-compliant WAV: mono, 44.1kHz, 16-bit PCM, <4.8s, <950KB
3. **Review** files in `/home/skypi/for_review/` (Pi 5) — named `Quote_##.wav` so duplicates sort together
4. **Approve** and add to the USB drive:
   ```bash
   # Plug Pi Zero into computer — it appears as USB drive "TESLA_CHIME"
   # Drag WAV files into lock_library/ on the drive
   # Or copy via SSH:
   scp /home/skypi/for_review/<filename>.wav carhorn@192.168.1.115:/tmp/
   ssh carhorn@192.168.1.115 "echo horny | sudo -S cp /tmp/<filename>.wav /mnt/tesla_usb/lock_library/"
   ```

### Adding Custom Sounds (No SSH Required)

The easiest way to add new sounds: **plug the Pi Zero into any computer** via the USB OTG data port. It appears as a USB mass storage device named `TESLA_CHIME`. Open it, drag WAV/MP3 files into the `lock_library/` folder, then unplug. The next boot (or `chime_rotator.py --advance`) will pick them up automatically.

### Duplicate Naming Convention

When the same quote exists across multiple units (e.g., "Alright then..." from both Duke Siege Tank and Duke Battlecruiser), each instance is saved as `Quote_01.wav`, `Quote_02.wav`, etc. This ensures all instances of the same quote sort together alphabetically.

### Audio Requirements (Tesla)
- **Filename**: `LockChime.wav` (exact, case-sensitive, at root of USB)
- **Format**: Uncompressed PCM WAV (not renamed MP3/M4A)
- **Size**: < 1,000,000 bytes (enforced: < 950,000)
- **Duration**: < 5 seconds (enforced: < 4.8s)
- **Specs**: 44.1 kHz, 16-bit, mono

## Configuration

### config.yaml
Located at `/opt/tesla-chime/config.yaml` (copy to `/etc/tesla-chime/config.yaml` on Pi Zero for custom paths). Key settings:

| Setting | Description |
|---------|-------------|
| `library_dir` | `/mnt/tesla_usb/lock_library` (on USB image) |
| `image_file` | `/var/lib/tesla-chime/usb_drive.img` (45 GB FAT32 loopback) |
| `target_name` | `LockChime.wav` |
| `max_bytes` | 950000 |
| `max_seconds` | 4.8 |
| `audio.sample_rate` | 44100 |
| `audio.channels` | 1 |
| `audio.bit_depth` | 16 |
| `gadget.label` | `TESLA_CHIME` |
| `gadget.image_size_mb` | 45000 |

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

### SSH Password Authentication
If SSH key auth is not configured, use password authentication. The Pi Zero IP is `192.168.1.115` (user: `carhorn`). Ensure `PasswordAuthentication yes` is set in `/etc/ssh/sshd_config` on the Pi Zero.

## License

MIT License - See LICENSE file for details.
