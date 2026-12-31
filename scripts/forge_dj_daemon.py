#!/usr/bin/env python3
"""
[AU] The Forge — Live Progressive YouTube/SoundCloud -> forge_native Opus DJ Daemon
Streams ANY length track (3-min song, 50-min mix, or live stream!) progressively into
addons/sourcemod/data/forge_audio/current.pcm so TF2 begins playing in ~2-3 seconds!

Zero pip dependencies — requires only python3, yt-dlp, and ffmpeg on the VPS host.
"""

import os
import re
import sys
import time
import subprocess
from pathlib import Path

COOKIES_PATH = Path("/etc/forge-dj-cookies.txt")
PREBUFFER_BYTES = 96000  # 2.0 seconds of 24kHz mono s16le PCM before starting playback

g_ytdlp_proc = None
g_ffmpeg_proc = None


def sanitize_title(title: str) -> str:
    clean = re.sub(r"[|\r\n]+", " ", title or "Requested Track").strip()
    return clean[:96] if clean else "Requested Track"


def stop_active_stream() -> None:
    global g_ytdlp_proc, g_ffmpeg_proc
    for proc in (g_ffmpeg_proc, g_ytdlp_proc):
        if proc is not None and proc.poll() is None:
            try:
                proc.terminate()
                proc.wait(timeout=2)
            except Exception:
                try:
                    proc.kill()
                except Exception:
                    pass
    g_ytdlp_proc = None
    g_ffmpeg_proc = None


def try_start_stream(audio_dir: Path, target: str, use_cookies: bool) -> tuple[bool, str]:
    global g_ytdlp_proc, g_ffmpeg_proc
    stop_active_stream()

    out_pcm = audio_dir / "current.pcm"
    print(f"[ForgeDJ] Resolving: {target} (cookies={use_cookies})", flush=True)

    # 1. Fast metadata-only lookup (ID + Title, ~1 second regardless of video length!)
    meta_cmd = [
        "yt-dlp",
        "--no-playlist",
        "--no-warnings",
        "--skip-download",
        "--print", "%(id)s",
        "--print", "%(title)s",
    ]
    if use_cookies:
        meta_cmd.extend(["--cookies", str(COOKIES_PATH)])
    meta_cmd.append(target)

    try:
        meta = subprocess.run(meta_cmd, capture_output=True, text=True, timeout=18, check=False)
    except Exception as exc:
        return False, f"yt-dlp metadata failed: {exc}"

    lines = [ln.strip() for ln in meta.stdout.splitlines() if ln.strip()]
    if meta.returncode != 0 or len(lines) < 2:
        err = (meta.stderr or "Could not find track.").strip().splitlines()[-1:] or ["Lookup failed"]
        print(f"[ForgeDJ] Lookup error: {err[0]}", flush=True)
        return False, err[0][:140]

    vid_id = lines[-2]
    title = sanitize_title(lines[-1])

    # 2. Launch progressive background pipeline: yt-dlp -o - | ffmpeg -> current.pcm
    if out_pcm.exists():
        out_pcm.unlink(missing_ok=True)

    dl_cmd = [
        "yt-dlp",
        "--no-playlist",
        "--no-warnings",
        "-q",
        "-f", "bestaudio/best/b",
        "-o", "-",
    ]
    if use_cookies:
        dl_cmd.extend(["--cookies", str(COOKIES_PATH)])
    dl_cmd.append(target)

    ff_cmd = [
        "ffmpeg",
        "-y",
        "-loglevel", "error",
        "-i", "pipe:0",
        "-vn",
        "-ac", "1",
        "-ar", "24000",
        "-f", "s16le",
        str(out_pcm),
    ]

    try:
        g_ytdlp_proc = subprocess.Popen(dl_cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        g_ffmpeg_proc = subprocess.Popen(ff_cmd, stdin=g_ytdlp_proc.stdout, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        if g_ytdlp_proc.stdout:
            g_ytdlp_proc.stdout.close()
    except Exception as exc:
        stop_active_stream()
        return False, f"Failed to start stream: {exc}"

    # 3. Wait ~1-3 seconds until 2s of PCM is buffered (starts playing immediately!)
    deadline = time.monotonic() + 20.0
    while time.monotonic() < deadline:
        if out_pcm.exists():
            size = out_pcm.stat().st_size
            if size >= PREBUFFER_BYTES:
                os.chmod(out_pcm, 0o644)
                print(f"[ForgeDJ] Streaming live: {title} ({vid_id})", flush=True)
                return True, f"OK|{vid_id}|{title}"
        if g_ffmpeg_proc.poll() is not None:
            # Finished fast (short clip!) or errored
            if out_pcm.exists() and out_pcm.stat().st_size >= 4800:
                os.chmod(out_pcm, 0o644)
                print(f"[ForgeDJ] Ready (short clip): {title} ({vid_id})", flush=True)
                return True, f"OK|{vid_id}|{title}"
            err_txt = ""
            if g_ffmpeg_proc.stderr:
                err_txt = g_ffmpeg_proc.stderr.read().decode("utf-8", errors="ignore").strip()
            stop_active_stream()
            print(f"[ForgeDJ] Stream error: {err_txt}", flush=True)
            return False, (err_txt[:120] if err_txt else "Audio stream failed.")
        time.sleep(0.15)

    stop_active_stream()
    return False, "Timed out buffering audio stream."


def process_request(audio_dir: Path, query: str) -> None:
    status_file = audio_dir / "ready.status"
    has_cookies = COOKIES_PATH.exists() and COOKIES_PATH.stat().st_size > 0
    raw = query.strip()

    is_url = raw.startswith("http://") or raw.startswith("https://")
    is_yt_id = bool(re.fullmatch(r"[A-Za-z0-9_-]{11}", raw))

    if is_url:
        ok, msg = try_start_stream(audio_dir, raw, has_cookies)
    elif is_yt_id:
        ok, msg = try_start_stream(audio_dir, f"https://www.youtube.com/watch?v={raw}", has_cookies)
    else:
        if has_cookies:
            ok, msg = try_start_stream(audio_dir, f"ytsearch1:{raw}", True)
            if not ok:
                print("[ForgeDJ] YouTube search failed, falling back to SoundCloud...", flush=True)
                ok, msg = try_start_stream(audio_dir, f"scsearch1:{raw}", False)
        else:
            ok, msg = try_start_stream(audio_dir, f"scsearch1:{raw}", False)

    status_file.write_text((msg if ok else f"ERR|{msg}") + "\n", encoding="utf-8")
    os.chmod(status_file, 0o644)


def main() -> None:
    if len(sys.argv) < 2:
        print("Usage: forge_dj_daemon.py <path/to/addons/sourcemod/data/forge_audio>")
        sys.exit(1)

    audio_dir = Path(sys.argv[1])
    audio_dir.mkdir(parents=True, exist_ok=True)
    trigger_file = audio_dir / "request.trigger"
    stop_file = audio_dir / "stop.trigger"

    print(f"[ForgeDJ] Watching {audio_dir} (progressive streaming mode) ...", flush=True)
    while True:
        try:
            if stop_file.exists():
                stop_file.unlink(missing_ok=True)
                stop_active_stream()
                print("[ForgeDJ] Stopped active stream via stop.trigger.", flush=True)
            if trigger_file.exists():
                content = trigger_file.read_text(encoding="utf-8", errors="ignore").splitlines()
                trigger_file.unlink(missing_ok=True)
                if content and content[0].strip():
                    process_request(audio_dir, content[0].strip())
        except Exception as exc:
            print(f"[ForgeDJ] Loop error: {exc}", flush=True)
        time.sleep(0.20)


if __name__ == "__main__":
    main()
