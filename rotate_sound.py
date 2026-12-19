#!/usr/bin/env python3
"""
USB OTG Mass Storage Sound Rotator for Raspberry Pi Zero 2 W.

This script manages a random rotation of custom sound files exposed via
USB Mass Storage gadget mode. Each time the gadget is accessed, a different
sounds.wav is served from the library.

Usage:
  python3 rotate_sound.py           # Rotate to a random sound and write sounds.wav to the USB image
  python3 rotate_sound.py --status  # Show current state and track list
  python3 rotate_sound.py --reset   # Reset rotation state
"""

import argparse
import json
import os
import random
import shutil
import tempfile
from pathlib import Path

# Configuration constants
BASE_DIR = Path("/home/carhorn")
LIBRARY_DIR = BASE_DIR / "sounds"
STATE_DIR = Path("/var/lib/pithumb")
STATE_FILE = STATE_DIR / "state.json"
IMG_FILE = BASE_DIR / "usb_gadget" / "usb_storage.img"
MOUNT_DIR = Path("/mnt/pithumb")
TARGET_NAME = "sounds.wav"


def list_tracks(library_dir: Path) -> list[Path]:
    """Return sorted list of valid audio files from library directory."""
    if not library_dir.exists():
        return []
    files = [
        p for p in library_dir.iterdir()
        if p.is_file() and not p.name.startswith(".") and p.suffix.lower() == ".wav"
    ]
    return sorted(files, key=lambda p: p.name.lower())


def load_state(state_file: Path) -> dict:
    """Load persistent state from JSON file."""
    if not state_file.exists():
        return {"last_filename": None}
    try:
        data = json.loads(state_file.read_text(encoding="utf-8"))
        return {"last_filename": data.get("last_filename")}
    except Exception:
        return {"last_filename": None}


def atomic_write_json(target: Path, payload: dict) -> None:
    """Crash-safe atomic JSON write with fsync."""
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(dir=str(target.parent), prefix=".state_", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(json.dumps(payload, indent=2) + "\n")
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp_path, target)
        dir_fd = os.open(str(target.parent), os.O_RDONLY)
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise


def pick_random_track(tracks: list[Path], state: dict) -> Path:
    """Pick a random track, avoiding the last one played if possible."""
    if not tracks:
        raise RuntimeError("No .wav files found in sounds library")
    last_name = state.get("last_filename")
    candidates = [t for t in tracks if t.name != last_name] if last_name else tracks
    if not candidates:
        candidates = tracks
    return random.choice(candidates)


def mount_and_stage_sound(wav_path: Path) -> None:
    """Mount loopback image, write sounds.wav atomically, unmount."""
    MOUNT_DIR.mkdir(parents=True, exist_ok=True)
    subprocess_check = __import__("subprocess")
    subprocess_check.run(["fsck.vfat", "-a", str(IMG_FILE)], check=True)
    subprocess_check.run(["mount", "-o", "loop,rw", str(IMG_FILE), str(MOUNT_DIR)], check=True)
    try:
        staged = MOUNT_DIR / f".{TARGET_NAME}.tmp"
        final = MOUNT_DIR / TARGET_NAME
        shutil.copyfile(wav_path, staged)
        os.replace(staged, final)
        subprocess_check.run(["sync"], check=True)
    finally:
        subprocess_check.run(["umount", str(MOUNT_DIR)], check=True)


def run_cycle() -> None:
    """Execute one rotation cycle: pick random sound, write to image, update state."""
    import subprocess
    tracks = list_tracks(LIBRARY_DIR)
    state = load_state(STATE_FILE)
    chosen = pick_random_track(tracks, state)

    mount_and_stage_sound(chosen)
    atomic_write_json(STATE_FILE, {"last_filename": chosen.name})
    print(f"Rotated sounds.wav -> {chosen.name} ({chosen.stat().st_size} bytes)")


def main() -> None:
    parser = argparse.ArgumentParser(description="USB OTG Mass Storage Sound Rotator")
    parser.add_argument("--status", action="store_true", help="Show current state and track list")
    parser.add_argument("--reset", action="store_true", help="Reset rotation state")
    args = parser.parse_args()

    if args.status:
        print(json.dumps({
            "state": load_state(STATE_FILE),
            "tracks": [p.name for p in list_tracks(LIBRARY_DIR)],
        }, indent=2))
        return

    if args.reset:
        atomic_write_json(STATE_FILE, {"last_filename": None})
        print("State reset to beginning")
        return

    run_cycle()


if __name__ == "__main__":
    main()
