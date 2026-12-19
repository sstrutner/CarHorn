# CarHorn - USB OTG Mass Storage Sound Rotator

Turns a Raspberry Pi Zero 2 W into a USB Mass Storage gadget that serves a
rotating `sounds.wav` file to whatever it's plugged into via the USB OTG port.

Each time the USB device is accessed, a different sound file from the library
is copied as `sounds.wav` on the virtual thumb drive.

## Hardware Requirements

- Raspberry Pi Zero 2 W
- Micro-USB data cable (connect Pi Zero **USB/OTG port** → host USB port, NOT the PWR IN port)
- Host device (Raspberry Pi 5, computer, etc.) with a USB Type-A port
- microSD card with Raspberry Pi OS Bookworm/Trixie

## Quick Start

### 1. On the Pi Zero 2 W

```bash
# Clone the project
git clone https://github.com/sstrutner/CarHorn.git /home/carhorn/CarHorn
cd /home/carhorn/CarHorn

# Run the installer (requires sudo)
sudo ./install.sh

# Reboot to activate USB gadget mode
sudo reboot
```

### 2. Connect the USB OTG Cable

Plug a micro-USB **data** cable from the Pi Zero's **USB port** (OTG data port,
not the PWR IN port) into a USB Type-A port on your host device (e.g. Pi 5).

### 3. Verify on the Host

On the host (e.g. Raspberry Pi 5):

```bash
# Should see the Pi Zero as a USB mass storage device
lsusb

# Should appear as a block device
lsblk

# Mount and check sounds.wav
sudo mount -o ro /dev/sdX /mnt/test
ls -lh /mnt/test/sounds.wav
sudo umount /mnt/test
```

### 4. Rotate the Sound

Each time you want a different `sounds.wav`:

```bash
# On the Pi Zero via SSH
ssh carhorn@<pi-zero-ip>
sudo python3 /home/carhorn/rotate_sound.py
```

Or let the systemd service handle it automatically on boot.

## Project Structure

```
CarHorn/
├── rotate_sound.py       # Core rotation script (random sounds.wav)
├── install.sh            # Idempotent Pi Zero installer
├── pithumb.service       # Systemd service unit
├── config.yaml           # Configuration
├── README.md             # This file
└── lock_library/         # Add your .wav files here (gitignored)
```

## How It Works

1. **Boot**: Pi Zero loads `dwc2` overlay in peripheral mode, `g_mass_storage`
   gadget attaches the FAT32 loopback image as a USB mass storage device
2. **Service**: `pithumb.service` runs `rotate_sound.py` on boot
3. **Rotation**: Picks a random `.wav` from `sounds/` library (avoiding the
   last one played), copies it as `sounds.wav` on the USB image
4. **Expose**: Host device reads `sounds.wav` from the USB mass storage device

## Adding Custom Sounds

Copy `.wav` files to the Pi Zero's sounds directory:

```bash
scp my_sound.wav carhorn@<pi-zero-ip>:/home/carhorn/sounds/
```

Then rotate:
```bash
ssh carhorn@<pi-zero-ip> "sudo python3 /home/carhorn/rotate_sound.py"
```

## Troubleshooting

### Gadget not appearing on host
```bash
# On Pi Zero - check dwc2 is in peripheral mode
grep dtoverlay=dwc2 /boot/firmware/config.txt
# Should show: dtoverlay=dwc2,dr_mode=peripheral

# Check UDC exists
ls /sys/class/udc/

# Check gadget module
lsmod | grep g_mass_storage

# Check dmesg
dmesg | grep -i mass_storage
```

### Physical connection checklist
- Cable connected to Pi Zero's **USB/OTG port** (not PWR IN)
- Cable is **data-capable** (not charge-only)
- Pi Zero is powered on (LED lit)

## License

MIT License
