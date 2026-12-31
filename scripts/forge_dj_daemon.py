#!/usr/bin/env python3
"""
[AU] The Forge — Live YouTube Music -> forge_native Opus DJ Companion Daemon
Watches TF2's shared Pterodactyl volume (addons/sourcemod/data/forge_audio/request.trigger),
fetches audio via yt-dlp + ffmpeg into 24kHz mono s16le PCM (current.pcm), and signals ready.status.

Zero pip dependencies — requires only python3, yt-dlp, and ffmpeg on the VPS host.
Usage:
    python3 forge_dj_daemon.py /var/lib/pterodactyl/volumes/<SERVER_UUID>/tf/addons/sourcemod/data/forge_audio
"""

import os
import re
import sys
import time
import shutil
import subprocess
from pathlib import Path

MAX_DURATION_SEC = 600  # 10-minute cap per song request
COOKIES_PATH = Path("/etc/forge-dj-cookies.txt")


def sanitize_title(title: str) -> str:
    clean = re.sub(r"[|\r\n]+", " ", title or "Requested Track").strip()
    return clean[:96] if clean else "Requested Track"


def process_request(audio_dir: Path, query: str) -> None:
    status_file = audio_dir / "ready.status"
    tmp_pcm = audio_dir / "current.pcm.tmp"
    out_pcm = audio_dir / "current.pcm"

    has_cookies = COOKIES_PATH.exists() and COOKIES_PATH.stat().st_size > 0
    target = query.strip()
    if not target.startswith("http://") and not target.startswith("https://"):
        if re.fullmatch(r"[A-Za-z0-9_-]{11}", target):
            target = f"https://www.youtube.com/watch?v={target}"
        else:
            # Use SoundCloud search by default (works cleanly on VPS IPs without YouTube sign-in),
            # or YouTube search if the server owner configured /etc/forge-dj-cookies.txt.
            target = f"ytsearch1:{target}" if has_cookies else f"scsearch1:{target}"

    print(f"[ForgeDJ] Fetching: {target} (cookies={has_cookies})", flush=True)

    # 1. Resolve direct audio stream URL, video/track ID, title, and duration
    cmd = [
        "yt-dlp",
        "--no-playlist",
        "--no-warnings",
        "-f", "bestaudio/best",
        "--print", "%(id)s",
        "--print", "%(title)s",
        "--print", "%(duration)s",
        "--print", "%(url)s",
    ]
    if has_cookies:
        cmd.extend(["--cookies", str(COOKIES_PATH)])
    cmd.append(target)

    try:
        meta = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=25,
            check=False,
        )
    except Exception as exc:
        status_file.write_text(f"ERR|yt-dlp failed: {exc}\n", encoding="utf-8")
        return

    lines = [ln.strip() for ln in meta.stdout.splitlines() if ln.strip()]
    if meta.returncode != 0 or len(lines) < 4:
        err = (meta.stderr or "Could not resolve YouTube audio.").strip().splitlines()[-1:] or ["Lookup failed"]
        status_file.write_text(f"ERR|{err[0][:140]}\n", encoding="utf-8")
        print(f"[ForgeDJ] Lookup error: {err[0]}", flush=True)
        return

    vid_id, raw_title, dur_str, stream_url = lines[0], lines[1], lines[2], lines[3]
    title = sanitize_title(raw_title)

    try:
        dur = float(dur_str) if dur_str and dur_str != "NA" else 0.0
    except ValueError:
        dur = 0.0

    if dur > MAX_DURATION_SEC:
        status_file.write_text(f"ERR|Track too long ({int(dur)}s > {MAX_DURATION_SEC}s max).\n", encoding="utf-8")
        return

    # 2. Transcode directly to 24kHz mono signed 16-bit LE PCM (capped at MAX_DURATION_SEC)
    try:
        ff = subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-loglevel", "error",
                "-i", stream_url,
                "-t", str(MAX_DURATION_SEC),
                "-vn",
                "-ac", "1",
                "-ar", "24000",
                "-f", "s16le",
                str(tmp_pcm),
            ],
            capture_output=True,
            text=True,
            timeout=90,
            check=False,
        )
    except Exception as exc:
        status_file.write_text(f"ERR|ffmpeg failed: {exc}\n", encoding="utf-8")
        return

    if ff.returncode != 0 or not tmp_pcm.exists() or tmp_pcm.stat().st_size < 4800:
        if tmp_pcm.exists():
            tmp_pcm.unlink(missing_ok=True)
        status_file.write_text("ERR|Audio transcode failed.\n", encoding="utf-8")
        print(f"[ForgeDJ] ffmpeg error: {ff.stderr}", flush=True)
        return

    # Make readable by Pterodactyl container user and atomically swap into place
    os.chmod(tmp_pcm, 0o644)
    shutil.move(str(tmp_pcm), str(out_pcm))
    status_file.write_text(f"OK|{vid_id}|{title}\n", encoding="utf-8")
    os.chmod(status_file, 0o644)
    print(f"[ForgeDJ] Ready: {title} ({vid_id}, {out_pcm.stat().st_size // 1024} KB)", flush=True)


def main() -> None:
    if len(sys.argv) < 2:
        print("Usage: forge_dj_daemon.py <path/to/addons/sourcemod/data/forge_audio>")
        sys.exit(1)

    audio_dir = Path(sys.argv[1])
    audio_dir.mkdir(parents=True, exist_ok=True)
    trigger_file = audio_dir / "request.trigger"

    print(f"[ForgeDJ] Watching {audio_dir} ...", flush=True)
    while True:
        try:
            if trigger_file.exists():
                content = trigger_file.read_text(encoding="utf-8", errors="ignore").splitlines()
                trigger_file.unlink(missing_ok=True)
                if content and content[0].strip():
                    process_request(audio_dir, content[0].strip())
        except Exception as exc:
            print(f"[ForgeDJ] Loop error: {exc}", flush=True)
        time.sleep(0.25)


if __name__ == "__main__":
    main()
