#!/usr/bin/env python3
"""
Tesla Custom Lock Chime Rotator for Raspberry Pi Zero 2 W USB Gadget.

This script manages a sequential rotation of custom lock chime sounds
exposed via USB Mass Storage gadget mode to a Tesla vehicle.

The audio library (lock_library/) lives on the USB mass storage image itself,
so new sounds can be added by mounting the image on any computer and dragging
in WAV files — no SSH required.
"""

import argparse
import json
import os
import shutil
import subprocess
import tempfile
import wave
from pathlib import Path

# Configuration constants
BASE_DIR = Path("/opt/tesla-chime")
STATE_DIR = Path("/var/lib/tesla-chime")
STATE_FILE = STATE_DIR / "state.json"
IMG_FILE = STATE_DIR / "usb_drive.img"
MOUNT_DIR = Path("/mnt/tesla_usb")
LIBRARY_ON_IMAGE = MOUNT_DIR / "lock_library"
TARGET_NAME = "LockChime.wav"
MAX_BYTES = 950_000
MAX_SECONDS = 4.8


def list_tracks(library_dir: Path) -> list[Path]:
    """Return sorted list of valid audio files from library directory."""
    if not library_dir.exists():
        return []
    files = [
        p for p in library_dir.iterdir()
        if p.is_file() and not p.name.startswith(".") and p.suffix.lower() in {".wav", ".mp3", ".m4a", ".ogg", ".flac"}
    ]
    return sorted(files, key=lambda p: p.name.lower())


def load_state(state_file: Path) -> dict:
    """Load persistent state from JSON file."""
    if not state_file.exists():
        return {"last_filename": None, "last_index": -1}
    try:
        data = json.loads(state_file.read_text(encoding="utf-8"))
        return {
            "last_filename": data.get("last_filename"),
            "last_index": int(data.get("last_index", -1)),
        }
    except Exception:
        return {"last_filename": None, "last_index": -1}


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


def next_track(tracks: list[Path], state: dict) -> tuple[int, Path]:
    """Determine next track to play based on current state."""
    if not tracks:
        raise RuntimeError("No audio files found in lock_library")
    last_name = state.get("last_filename")
    last_idx = state.get("last_index", -1)

    if last_name:
        for idx, path in enumerate(tracks):
            if path.name == last_name:
                return (idx + 1) % len(tracks), tracks[(idx + 1) % len(tracks)]

    next_idx = (last_idx + 1) % len(tracks) if last_idx >= 0 else 0
    return next_idx, tracks[next_idx]


def build_compliant_wav(src: Path, dst: Path) -> None:
    """Transcode source audio to compliant PCM WAV (<1MB, <5s, 44.1kHz, 16-bit mono)."""
    tmp_wav = dst.with_suffix(".tmp.wav")
    cmd = [
        "ffmpeg", "-y", "-v", "error",
        "-i", str(src),
        "-t", str(MAX_SECONDS),
        "-ac", "1",
        "-ar", "44100",
        "-c:a", "pcm_s16le",
        str(tmp_wav),
    ]
    subprocess.run(cmd, check=True)

    with wave.open(str(tmp_wav), "rb") as wf:
        frames = wf.getnframes()
        rate = wf.getframerate()
        duration = frames / float(rate) if rate else 0.0

    size = tmp_wav.stat().st_size
    if duration > 5.0 or size >= MAX_BYTES:
        raise ValueError(f"Generated WAV exceeds limits: {duration:.2f}s, {size} bytes")

    os.replace(tmp_wav, dst)


def gadget_control(action: str) -> None:
    """Attach or detach the USB mass storage gadget."""
    if action == "detach":
        subprocess.run(["modprobe", "-r", "g_mass_storage"], check=False)
    elif action == "attach":
        subprocess.run(
            ["modprobe", "g_mass_storage", f"file={IMG_FILE}", "removable=1", "ro=1", "stall=0"],
            check=True,
        )


def mount_image() -> None:
    """Mount the USB loopback image at MOUNT_DIR."""
    MOUNT_DIR.mkdir(parents=True, exist_ok=True)
    subprocess.run(["fsck.vfat", "-a", str(IMG_FILE)], check=True)
    subprocess.run(["mount", "-o", "loop", str(IMG_FILE), str(MOUNT_DIR)], check=True)


def unmount_image() -> None:
    """Unmount the USB loopback image."""
    subprocess.run(["umount", str(MOUNT_DIR)], check=True)


def stage_chime(wav_path: Path) -> None:
    """Write LockChime.wav to the already-mounted image atomically."""
    staged = MOUNT_DIR / f".{TARGET_NAME}.tmp"
    final = MOUNT_DIR / TARGET_NAME
    shutil.copyfile(wav_path, staged)
    os.replace(staged, final)
    subprocess.run(["sync"], check=True)


def run_cycle(advance: bool = True) -> None:
    """Execute one rotation cycle: pick track, transcode, write to image, update state."""
    gadget_control("detach")
    try:
        mount_image()
        try:
            tracks = list_tracks(LIBRARY_ON_IMAGE)
            state = load_state(STATE_FILE)
            idx, chosen = next_track(tracks, state) if advance else (max(0, state["last_index"]), tracks[max(0, state["last_index"])])

            with tempfile.TemporaryDirectory(prefix="chime_") as tmpdir:
                staged_wav = Path(tmpdir) / TARGET_NAME
                build_compliant_wav(chosen, staged_wav)
                stage_chime(staged_wav)
                atomic_write_json(STATE_FILE, {"last_filename": chosen.name, "last_index": idx})
        finally:
            unmount_image()
    finally:
        gadget_control("attach")


def main() -> None:
    parser = argparse.ArgumentParser(description="Tesla Lock Chime Rotator")
    parser.add_argument("--advance", action="store_true", help="Advance to next track and update gadget")
    parser.add_argument("--status", action="store_true", help="Show current state and track list")
    parser.add_argument("--reset", action="store_true", help="Reset state to beginning")
    parser.add_argument("--validate-library", action="store_true", help="Validate all tracks in library")
    args = parser.parse_args()

    if args.status:
        gadget_control("detach")
        try:
            mount_image()
            try:
                tracks = list_tracks(LIBRARY_ON_IMAGE)
                print(json.dumps({
                    "state": load_state(STATE_FILE),
                    "tracks": [p.name for p in tracks],
                }, indent=2))
            finally:
                unmount_image()
        finally:
            gadget_control("attach")
        return

    if args.reset:
        atomic_write_json(STATE_FILE, {"last_filename": None, "last_index": -1})
        print("State reset to beginning")
        return

    if args.validate_library:
        gadget_control("detach")
        try:
            mount_image()
            try:
                tracks = list_tracks(LIBRARY_ON_IMAGE)
                for track in tracks:
                    try:
                        with tempfile.TemporaryDirectory() as tmpdir:
                            test_out = Path(tmpdir) / "test.wav"
                            build_compliant_wav(track, test_out)
                            print(f"OK: {track.name}")
                    except Exception as e:
                        print(f"FAIL: {track.name} - {e}")
            finally:
                unmount_image()
        finally:
            gadget_control("attach")
        return

    run_cycle(advance=True if args.advance or not args.status else False)


if __name__ == "__main__":
    main()
