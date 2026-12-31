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


def try_fetch_and_transcode(audio_dir: Path, target: str, use_cookies: bool) -> tuple[bool, str]:
    tmp_pcm = audio_dir / "current.pcm.tmp"
    out_pcm = audio_dir / "current.pcm"
    dl_dir = Path("/tmp/forge_dj_dl")
    shutil.rmtree(dl_dir, ignore_errors=True)
    dl_dir.mkdir(parents=True, exist_ok=True)

    print(f"[ForgeDJ] Fetching: {target} (cookies={use_cookies})", flush=True)

    cmd = [
        "yt-dlp",
        "--no-playlist",
        "--no-warnings",
        "-f", "bestaudio/best/b",
        "--max-filesize", "35M",
        "--print", "%(id)s",
        "--print", "%(title)s",
        "--print", "%(duration)s",
        "--no-simulate",
        "-o", str(dl_dir / "track.%(ext)s"),
    ]
    if use_cookies:
        cmd.extend(["--cookies", str(COOKIES_PATH)])
    cmd.append(target)

    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=45, check=False)
    except Exception as exc:
        shutil.rmtree(dl_dir, ignore_errors=True)
        return False, f"yt-dlp failed: {exc}"

    lines = [ln.strip() for ln in res.stdout.splitlines() if ln.strip()]
    downloaded = [p for p in dl_dir.glob("track.*") if p.is_file() and not p.name.endswith(".part")]
    if res.returncode != 0 or len(lines) < 3 or not downloaded:
        err = (res.stderr or "Could not fetch audio.").strip().splitlines()[-1:] or ["Lookup failed"]
        shutil.rmtree(dl_dir, ignore_errors=True)
        print(f"[ForgeDJ] Fetch error: {err[0]}", flush=True)
        return False, err[0][:140]

    vid_id, raw_title, dur_str = lines[-3], lines[-2], lines[-1]
    filepath = str(downloaded[0])
    title = sanitize_title(raw_title)

    try:
        dur = float(dur_str) if dur_str and dur_str != "NA" else 0.0
    except ValueError:
        dur = 0.0

    if dur > MAX_DURATION_SEC:
        shutil.rmtree(dl_dir, ignore_errors=True)
        return False, f"Track too long ({int(dur)}s > {MAX_DURATION_SEC}s max)."

    try:
        ff = subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-loglevel", "error",
                "-i", filepath,
                "-t", str(MAX_DURATION_SEC),
                "-vn",
                "-ac", "1",
                "-ar", "24000",
                "-f", "s16le",
                str(tmp_pcm),
            ],
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )
    except Exception as exc:
        shutil.rmtree(dl_dir, ignore_errors=True)
        return False, f"ffmpeg failed: {exc}"

    shutil.rmtree(dl_dir, ignore_errors=True)

    if ff.returncode != 0 or not tmp_pcm.exists() or tmp_pcm.stat().st_size < 4800:
        if tmp_pcm.exists():
            tmp_pcm.unlink(missing_ok=True)
        print(f"[ForgeDJ] ffmpeg error: {ff.stderr}", flush=True)
        return False, "Audio transcode failed."

    os.chmod(tmp_pcm, 0o644)
    shutil.move(str(tmp_pcm), str(out_pcm))
    print(f"[ForgeDJ] Ready: {title} ({vid_id}, {out_pcm.stat().st_size // 1024} KB)", flush=True)
    return True, f"OK|{vid_id}|{title}"


def process_request(audio_dir: Path, query: str) -> None:
    status_file = audio_dir / "ready.status"
    has_cookies = COOKIES_PATH.exists() and COOKIES_PATH.stat().st_size > 0
    raw = query.strip()

    is_url = raw.startswith("http://") or raw.startswith("https://")
    is_yt_id = bool(re.fullmatch(r"[A-Za-z0-9_-]{11}", raw))

    if is_url:
        ok, msg = try_fetch_and_transcode(audio_dir, raw, has_cookies)
    elif is_yt_id:
        ok, msg = try_fetch_and_transcode(audio_dir, f"https://www.youtube.com/watch?v={raw}", has_cookies)
    else:
        # Free-text song search: try YouTube (if cookies present), auto-fallback to SoundCloud
        if has_cookies:
            ok, msg = try_fetch_and_transcode(audio_dir, f"ytsearch1:{raw}", True)
            if not ok:
                print("[ForgeDJ] YouTube search failed, falling back to SoundCloud...", flush=True)
                ok, msg = try_fetch_and_transcode(audio_dir, f"scsearch1:{raw}", False)
        else:
            ok, msg = try_fetch_and_transcode(audio_dir, f"scsearch1:{raw}", False)

    status_file.write_text((msg if ok else f"ERR|{msg}") + "\n", encoding="utf-8")
    os.chmod(status_file, 0o644)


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
