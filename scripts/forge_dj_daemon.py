#!/usr/bin/env python3
"""
[AU] The Forge — Shared In-Game + Web YouTube/SoundCloud Opus DJ Daemon
- Progressive streaming: yt-dlp -o - | ffmpeg -> current.pcm (~2s startup for ANY length!)
- Shared server queue synced between TF2 (!dj / !queue / !skip / !stopmusic) and docs/radio.html
- Built-in CORS HTTP JSON API on 127.0.0.1:8765 (reverse-proxy via Nginx/Caddy at https://monkemusic.duckdns.org)

Zero pip dependencies — requires only python3, yt-dlp, and ffmpeg on the VPS host.
"""

import json
import math
import os
import re
import sqlite3
import struct
import sys
import time
import threading
import subprocess
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

COOKIES_PATH = Path("/etc/forge-dj-cookies.txt")
PREBUFFER_BYTES = 96000  # 2.0s of 24kHz mono s16le PCM before starting playback
API_HOST = "127.0.0.1"
API_PORT = 8765
MAX_QUEUE_LEN = 25

g_lock = threading.Lock()
g_audio_dir: Path = Path(".")
g_ytdlp_proc = None
g_ffmpeg_proc = None
g_now_playing = None  # {"id", "title", "requester", "started_at"}
g_queue = []          # list of {"query", "requester", "title"}


def sanitize_text(text: str, maxlen: int = 96) -> str:
    clean = re.sub(r"[|\r\n]+", " ", text or "").strip()
    return clean[:maxlen] if clean else "Unknown"


def write_queue_snapshot() -> None:
    """Write human-readable queue.txt so TF2's !queue command displays the live queue."""
    try:
        qfile = g_audio_dir / "queue.txt"
        lines = []
        if g_now_playing:
            lines.append(f"NOW|{g_now_playing['title']}|{g_now_playing['requester']}")
        for item in g_queue:
            lines.append(f"Q|{item.get('title') or item['query']}|{item['requester']}")
        qfile.write_text("\n".join(lines) + ("\n" if lines else ""), encoding="utf-8")
        os.chmod(qfile, 0o644)
    except Exception as exc:
        print(f"[ForgeDJ] queue.txt write error: {exc}", flush=True)


def stop_active_stream_locked() -> None:
    global g_ytdlp_proc, g_ffmpeg_proc, g_now_playing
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
    g_now_playing = None
    write_queue_snapshot()


def try_start_stream(target: str, use_cookies: bool) -> tuple[bool, str, str, str]:
    """Returns (ok, vid_id, title_or_err, stream_started)."""
    global g_ytdlp_proc, g_ffmpeg_proc

    out_pcm = g_audio_dir / "current.pcm"
    print(f"[ForgeDJ] Resolving: {target} (cookies={use_cookies})", flush=True)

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
        return False, "", f"yt-dlp metadata failed: {exc}", ""

    lines = [ln.strip() for ln in meta.stdout.splitlines() if ln.strip()]
    if meta.returncode != 0 or len(lines) < 2:
        err = (meta.stderr or "Could not find track.").strip().splitlines()[-1:] or ["Lookup failed"]
        print(f"[ForgeDJ] Lookup error: {err[0]}", flush=True)
        return False, "", err[0][:140], ""

    vid_id = lines[-2]
    title = sanitize_text(lines[-1], 96)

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
        yt_p = subprocess.Popen(dl_cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        ff_p = subprocess.Popen(ff_cmd, stdin=yt_p.stdout, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        if yt_p.stdout:
            yt_p.stdout.close()
        g_ytdlp_proc = yt_p
        g_ffmpeg_proc = ff_p
    except Exception as exc:
        stop_active_stream_locked()
        return False, "", f"Failed to start stream: {exc}", ""

    deadline = time.monotonic() + 20.0
    while time.monotonic() < deadline:
        if out_pcm.exists() and out_pcm.stat().st_size >= PREBUFFER_BYTES:
            os.chmod(out_pcm, 0o644)
            print(f"[ForgeDJ] Streaming live: {title} ({vid_id})", flush=True)
            return True, vid_id, title, "ok"
        if ff_p.poll() is not None:
            if out_pcm.exists() and out_pcm.stat().st_size >= 4800:
                os.chmod(out_pcm, 0o644)
                print(f"[ForgeDJ] Ready (short clip): {title} ({vid_id})", flush=True)
                return True, vid_id, title, "ok"
            err_txt = ""
            if ff_p.stderr:
                err_txt = ff_p.stderr.read().decode("utf-8", errors="ignore").strip()
            stop_active_stream_locked()
            print(f"[ForgeDJ] Stream error: {err_txt}", flush=True)
            return False, "", (err_txt[:120] if err_txt else "Audio stream failed."), ""
        time.sleep(0.15)

    stop_active_stream_locked()
    return False, "", "Timed out buffering audio stream.", ""


def resolve_youtube_oembed_title(url: str) -> str:
    """Fetch public video title via YouTube oEmbed (no cookies needed) for SoundCloud fallback."""
    try:
        oembed_url = "https://www.youtube.com/oembed?format=json&url=" + urllib.parse.quote(url, safe="")
        req = urllib.request.Request(oembed_url, headers={"User-Agent": "ForgeDJ/1.0"})
        with urllib.request.urlopen(req, timeout=6) as resp:
            data = json.loads(resp.read().decode("utf-8", errors="ignore"))
            title = sanitize_text(str(data.get("title", "")), 96)
            return title if title and title != "Unknown" else ""
    except Exception:
        return ""


def clean_search_query(title: str) -> str:
    """Strip YouTube-style brackets/punctuation so SoundCloud search actually matches."""
    s = re.sub(r"[\(\[\{].*?[\)\]\}]", " ", title or "")
    s = re.sub(r"[^A-Za-z0-9\s'-]+", " ", s)
    s = re.sub(r"\s+", " ", s).strip()
    words = s.split()
    return " ".join(words[:7]) if words else ""


def play_entry_now(query: str, requester: str) -> tuple[bool, str]:
    global g_now_playing
    status_file = g_audio_dir / "ready.status"
    has_cookies = COOKIES_PATH.exists() and COOKIES_PATH.stat().st_size > 0
    raw = query.strip()

    is_url = raw.startswith("http://") or raw.startswith("https://")
    is_yt_id = bool(re.fullmatch(r"[A-Za-z0-9_-]{11}", raw))

    with g_lock:
        stop_active_stream_locked()

        if is_url:
            ok, vid_id, msg, _ = try_start_stream(raw, has_cookies)
            if not ok and ("youtube.com" in raw or "youtu.be" in raw):
                title_hint = clean_search_query(resolve_youtube_oembed_title(raw))
                if title_hint:
                    print(f"[ForgeDJ] YouTube URL auth failed; falling back to SoundCloud for '{title_hint}'...", flush=True)
                    ok, vid_id, msg, _ = try_start_stream(f"scsearch1:{title_hint}", False)
        elif is_yt_id:
            yt_url = f"https://www.youtube.com/watch?v={raw}"
            ok, vid_id, msg, _ = try_start_stream(yt_url, has_cookies)
            if not ok:
                title_hint = clean_search_query(resolve_youtube_oembed_title(yt_url))
                if title_hint:
                    print(f"[ForgeDJ] YouTube ID auth failed; falling back to SoundCloud for '{title_hint}'...", flush=True)
                    ok, vid_id, msg, _ = try_start_stream(f"scsearch1:{title_hint}", False)
        else:
            if has_cookies:
                ok, vid_id, msg, _ = try_start_stream(f"ytsearch1:{raw}", True)
                if not ok:
                    print("[ForgeDJ] YouTube search failed, falling back to SoundCloud...", flush=True)
                    ok, vid_id, msg, _ = try_start_stream(f"scsearch1:{raw}", False)
            else:
                ok, vid_id, msg, _ = try_start_stream(f"scsearch1:{raw}", False)

        if ok:
            g_now_playing = {
                "id": vid_id,
                "title": msg,
                "requester": sanitize_text(requester, 48),
                "started_at": int(time.time()),
            }
            write_queue_snapshot()
            status_file.write_text(f"OK|{vid_id}|{msg}|{g_now_playing['requester']}\n", encoding="utf-8")
            os.chmod(status_file, 0o644)
            return True, msg
        else:
            write_queue_snapshot()
            status_file.write_text(f"ERR|{msg}\n", encoding="utf-8")
            os.chmod(status_file, 0o644)
            return False, msg


def enqueue_or_play(query: str, requester: str) -> dict:
    clean_req = sanitize_text(requester or "Web DJ", 48)
    clean_q = sanitize_text(query, 240)
    if not clean_q:
        return {"ok": False, "error": "Empty song query."}

    with g_lock:
        if g_now_playing is not None:
            if len(g_queue) >= MAX_QUEUE_LEN:
                return {"ok": False, "error": f"Queue is full ({MAX_QUEUE_LEN} tracks max)."}
            g_queue.append({"query": clean_q, "title": clean_q, "requester": clean_req})
            pos = len(g_queue)
            write_queue_snapshot()
            status_file = g_audio_dir / "ready.status"
            status_file.write_text(f"QUEUED|{pos}|{clean_q}|{clean_req}\n", encoding="utf-8")
            os.chmod(status_file, 0o644)
            print(f"[ForgeDJ] Queued #{pos}: {clean_q} (by {clean_req})", flush=True)
            return {"ok": True, "queued": True, "position": pos}

    # Nothing currently playing -> start immediately!
    ok, msg = play_entry_now(clean_q, clean_req)
    return {"ok": ok, "queued": False, "title": msg if ok else "", "error": "" if ok else msg}


def advance_queue() -> dict:
    next_item = None
    with g_lock:
        if g_queue:
            next_item = g_queue.pop(0)
            write_queue_snapshot()
        else:
            stop_active_stream_locked()
            status_file = g_audio_dir / "ready.status"
            status_file.write_text("STOPPED\n", encoding="utf-8")
            os.chmod(status_file, 0o644)
            return {"ok": True, "playing": False}

    ok, msg = play_entry_now(next_item["query"], next_item["requester"])
    return {"ok": ok, "playing": ok, "title": msg if ok else "", "error": "" if ok else msg}


_g_vpk_entries = None   # normalized model path -> (vpk_dir_path, archive_idx, offset, length, preload_bytes)
_g_mdl_bbox_cache = {}  # model path -> (minx, miny, minz, maxx, maxy, maxz)


def _read_cstr(f) -> str:
    buf = bytearray()
    while True:
        b = f.read(1)
        if not b or b == b"\x00":
            break
        buf.extend(b)
    return buf.decode("utf-8", errors="ignore")


def _build_vpk_mdl_index() -> dict:
    """Lazily index .mdl entries inside tf2_misc_dir.vpk and hl2_misc_dir.vpk."""
    global _g_vpk_entries
    if _g_vpk_entries is not None:
        return _g_vpk_entries
    idx = {}
    try:
        tf_dir = g_audio_dir.parents[3]
        srv_root = g_audio_dir.parents[4]
        vpk_candidates = [
            tf_dir / "tf2_misc_dir.vpk",
            srv_root / "hl2" / "hl2_misc_dir.vpk",
        ]
        for vpk_path in vpk_candidates:
            if not vpk_path.exists():
                continue
            with open(vpk_path, "rb") as f:
                sig, ver, tree_size = struct.unpack("<III", f.read(12))
                if sig != 0x55AA1234:
                    continue
                if ver == 2:
                    f.seek(16, os.SEEK_CUR)  # v2 extra header fields
                while True:
                    ext = _read_cstr(f)
                    if not ext:
                        break
                    is_mdl = (ext.lower() == "mdl")
                    while True:
                        folder = _read_cstr(f)
                        if not folder:
                            break
                        while True:
                            fname = _read_cstr(f)
                            if not fname:
                                break
                            crc, preload_bytes, arch_idx, entry_off, entry_len, term = struct.unpack("<IHHIIH", f.read(18))
                            preload = f.read(preload_bytes) if preload_bytes > 0 else b""
                            if is_mdl:
                                norm = f"{folder}/{fname}.mdl".lower().replace("\\", "/")
                                if norm not in idx:
                                    idx[norm] = (vpk_path, arch_idx, entry_off, entry_len, preload)
    except Exception as e:
        print(f"[ForgePortal] VPK index note: {e}", flush=True)
    _g_vpk_entries = idx
    return idx


def _get_mdl_bbox(model_path: str) -> tuple:
    """Return (minx, miny, minz, maxx, maxy, maxz) in Hammer units for a TF2/HL2 .mdl."""
    norm = model_path.strip().lower().replace("\\", "/").lstrip("/")
    if norm in _g_mdl_bbox_cache:
        return _g_mdl_bbox_cache[norm]

    header = b""
    # 1) Check loose file on disk first (custom models)
    try:
        loose = g_audio_dir.parents[3] / norm
        if loose.exists():
            with open(loose, "rb") as f:
                header = f.read(160)
    except Exception:
        pass

    # 2) Check VPK archive
    if len(header) < 152:
        vpk_idx = _build_vpk_mdl_index()
        entry = vpk_idx.get(norm)
        if entry is not None:
            vpk_path, arch_idx, entry_off, entry_len, preload = entry
            try:
                if len(preload) >= 152:
                    header = preload[:160]
                elif arch_idx != 0x7FFF:
                    arch_name = vpk_path.name.replace("_dir.vpk", f"_{arch_idx:03d}.vpk")
                    arch_path = vpk_path.parent / arch_name
                    if arch_path.exists():
                        with open(arch_path, "rb") as af:
                            af.seek(entry_off)
                            header = preload + af.read(max(0, 160 - len(preload)))
            except Exception:
                pass

    if len(header) >= 152 and header[:4] == b"IDST":
        hmin = struct.unpack_from("<fff", header, 0x68)
        hmax = struct.unpack_from("<fff", header, 0x74)
        vmin = struct.unpack_from("<fff", header, 0x80)
        vmax = struct.unpack_from("<fff", header, 0x8C)
        # Prefer hull_min/max when non-degenerate, else view_bbmin/max
        hx, hy, hz = hmax[0] - hmin[0], hmax[1] - hmin[1], hmax[2] - hmin[2]
        if hx > 1.0 or hy > 1.0 or hz > 1.0:
            bbox = (hmin[0], hmin[1], hmin[2], hmax[0], hmax[1], hmax[2])
        else:
            vx, vy, vz = vmax[0] - vmin[0], vmax[1] - vmin[1], vmax[2] - vmin[2]
            if vx > 1.0 or vy > 1.0 or vz > 1.0:
                bbox = (vmin[0], vmin[1], vmin[2], vmax[0], vmax[1], vmax[2])
            else:
                bbox = (-18.0, -18.0, 0.0, 18.0, 18.0, 36.0)
        _g_mdl_bbox_cache[norm] = bbox
        return bbox

    # 3) Smart fallback based on model filename keywords
    if any(k in norm for k in ("wall", "fence", "plate", "door", "window", "panel")):
        bbox = (-4.0, -48.0, 0.0, 4.0, 48.0, 96.0)
    elif any(k in norm for k in ("floor", "roof", "platform", "bridge", "slab", "plank")):
        bbox = (-48.0, -48.0, -4.0, 48.0, 48.0, 4.0)
    elif any(k in norm for k in ("beam", "pipe", "post", "pillar", "pole", "log")):
        bbox = (-8.0, -8.0, 0.0, 8.0, 8.0, 96.0)
    elif any(k in norm for k in ("barrel", "drum", "trash", "bin", "chair")):
        bbox = (-16.0, -16.0, 0.0, 16.0, 16.0, 42.0)
    elif any(k in norm for k in ("truck", "car", "van", "train", "container", "trailer")):
        bbox = (-96.0, -42.0, 0.0, 96.0, 42.0, 80.0)
    else:
        bbox = (-24.0, -24.0, 0.0, 24.0, 24.0, 48.0)
    _g_mdl_bbox_cache[norm] = bbox
    return bbox


def _infer_prop_color(model_path: str, r: int, g: int, b: int) -> tuple:
    """Use the player's Color Tool tint if painted; otherwise pick a clean TF2 material tone."""
    if not (r >= 248 and g >= 248 and b >= 248):
        return (r, g, b)
    m = model_path.lower()
    if any(k in m for k in ("wood", "plank", "crate", "pallet", "fence", "log", "hay", "barn", "table", "chair", "desk", "bench")):
        return (188, 138, 88)
    if any(k in m for k in ("metal", "steel", "iron", "beam", "girder", "pipe", "barrel", "drum", "vent", "duct", "container", "train", "truck", "car", "cart", "crane", "door")):
        return (126, 146, 170)
    if any(k in m for k in ("concrete", "brick", "stone", "rock", "wall", "slab", "block", "cinder", "chimney", "pillar")):
        return (158, 166, 176)
    if any(k in m for k in ("red", "explosive", "tnt", "bomb", "fire", "hazard")):
        return (206, 86, 78)
    if any(k in m for k in ("blu", "blue", "water", "ice")):
        return (92, 138, 174)
    if any(k in m for k in ("glass", "window")):
        return (136, 214, 240)
    if any(k in m for k in ("tree", "bush", "pine", "shrub", "grass", "foliage", "plant")):
        return (96, 162, 92)
    return (176, 168, 154)


def _rotate_source(lx: float, ly: float, lz: float, pitch_deg: float, yaw_deg: float, roll_deg: float) -> tuple:
    """Apply Source Engine Euler rotation (pitch=Y, yaw=Z, roll=X)."""
    pr = math.radians(pitch_deg)
    yr = math.radians(yaw_deg)
    rr = math.radians(roll_deg)
    cp, sp = math.cos(pr), math.sin(pr)
    cy, sy = math.cos(yr), math.sin(yr)
    cr, sr = math.cos(rr), math.sin(rr)
    # Forward, Right, Up basis vectors from AngleVectors (Source Engine convention)
    fx, fy, fz = cp * cy, cp * sy, -sp
    rx, ry, rz = (-1.0 * sr * sp * cy + -1.0 * cr * -sy), (-1.0 * sr * sp * sy + -1.0 * cr * cy), -1.0 * sr * cp
    ux, uy, uz = (cr * sp * cy + -sr * -sy), (cr * sp * sy + -sr * cy), cr * cp
    # Local +X = Forward, +Y = Left (-Right), +Z = Up
    wx = lx * fx - ly * rx + lz * ux
    wy = lx * fy - ly * ry + lz * uy
    wz = lx * fz - ly * rz + lz * uz
    return (wx, wy, wz)


def parse_blueprint_preview(bp_file: Path, max_pts: int = 160) -> list:
    """Parse a .tf2sb file into normalized 3D rotated boxes:
    [[cx, cy, cz, hx, hy, hz, pitch, yaw, roll, r, g, b], ...]"""
    if not bp_file.exists():
        return []
    raw_boxes = []
    try:
        for line in bp_file.read_text(encoding="utf-8", errors="ignore").splitlines():
            parts = line.strip().split(" ")
            if len(parts) < 14 or parts[0].startswith(";"):
                continue
            try:
                model = parts[2]
                ox, oy, oz = float(parts[3]), float(parts[4]), float(parts[5])
                pitch, yaw, roll = float(parts[6]), float(parts[7]), float(parts[8])
                sc = float(parts[10])
                r = max(0, min(255, int(parts[11])))
                g = max(0, min(255, int(parts[12])))
                b = max(0, min(255, int(parts[13])))
                if sc <= 0.05 or sc > 10.0:
                    sc = 1.0
                bminx, bminy, bminz, bmaxx, bmaxy, bmaxz = _get_mdl_bbox(model)
                # Local center offset & half-extents scaled by prop scale
                lcx = (bminx + bmaxx) * 0.5 * sc
                lcy = (bminy + bmaxy) * 0.5 * sc
                lcz = (bminz + bmaxz) * 0.5 * sc
                hx = max(3.0, (bmaxx - bminx) * 0.5 * sc)
                hy = max(3.0, (bmaxy - bminy) * 0.5 * sc)
                hz = max(3.0, (bmaxz - bminz) * 0.5 * sc)
                dx, dy, dz = _rotate_source(lcx, lcy, lcz, pitch, yaw, roll)
                cr, cg, cb = _infer_prop_color(model, r, g, b)
                raw_boxes.append((ox + dx, oy + dy, oz + dz, hx, hy, hz, pitch, yaw, roll, cr, cg, cb))
            except ValueError:
                continue
    except Exception:
        return []

    if not raw_boxes:
        return []

    if len(raw_boxes) > max_pts:
        step = len(raw_boxes) / float(max_pts)
        raw_boxes = [raw_boxes[int(i * step)] for i in range(max_pts)]

    # Compute overall world bounds including prop half-extents so even 2-prop builds frame nicely
    minx = min(b[0] - max(b[3], b[4], b[5]) for b in raw_boxes)
    maxx = max(b[0] + max(b[3], b[4], b[5]) for b in raw_boxes)
    miny = min(b[1] - max(b[3], b[4], b[5]) for b in raw_boxes)
    maxy = max(b[1] + max(b[3], b[4], b[5]) for b in raw_boxes)
    minz = min(b[2] - max(b[3], b[4], b[5]) for b in raw_boxes)
    maxz = max(b[2] + max(b[3], b[4], b[5]) for b in raw_boxes)

    cx = (minx + maxx) * 0.5
    cy = (miny + maxy) * 0.5
    cz = (minz + maxz) * 0.5
    span = max(maxx - minx, maxy - miny, maxz - minz, 24.0)
    half = span * 0.5

    out = []
    for bx, by, bz, hx, hy, hz, pitch, yaw, roll, r, g, b in raw_boxes:
        out.append([
            round((bx - cx) / half, 3),
            round((by - cy) / half, 3),
            round((bz - cz) / half, 3),
            round(max(0.025, hx / half), 3),
            round(max(0.025, hy / half), 3),
            round(max(0.025, hz / half), 3),
            round(pitch, 1),
            round(yaw, 1),
            round(roll, 1),
            r, g, b,
        ])
    return out


def query_sqlite_readonly(db_path: Path, sql: str, params: tuple = ()) -> list[dict]:
    if not db_path.exists():
        return []
    conn = None
    try:
        conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=2.0)
        conn.row_factory = sqlite3.Row
        cur = conn.execute(sql, params)
        return [dict(row) for row in cur.fetchall()]
    except Exception as exc:
        print(f"[ForgeAPI] SQLite read error ({db_path.name}): {exc}", flush=True)
        return []
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass


class DjApiHandler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        return  # quiet HTTP access logs

    def _send_json(self, code: int, payload: dict):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()
        self.wfile.write(body)

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path.endswith("/api/state") or path == "/state":
            with g_lock:
                elapsed = 0
                if g_now_playing:
                    elapsed = max(0, int(time.time()) - g_now_playing["started_at"])
                state = {
                    "now_playing": g_now_playing,
                    "elapsed": elapsed,
                    "queue": list(g_queue),
                }
            self._send_json(200, state)
        elif path.endswith("/api/studio/catalog"):
            cat_file = g_audio_dir.parent / "forge_studio" / "hats_catalog.json"
            if cat_file.exists():
                body = cat_file.read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Access-Control-Allow-Origin", "*")
                self.end_headers()
                self.wfile.write(body)
            else:
                self._send_json(404, {"ok": False, "error": "Hat catalog not exported yet — reload tf2itemplugin_cosmetics on the server."})
        elif path.endswith("/api/portal/status"):
            status_file = g_audio_dir.parent / "forge_studio" / "server_status.json"
            if status_file.exists():
                try:
                    st = json.loads(status_file.read_text(encoding="utf-8", errors="ignore"))
                    age = int(time.time()) - int(st.get("updated_at", 0))
                    st["ok"] = True
                    st["online"] = (age < 45)
                    st["age_sec"] = max(0, age)
                    self._send_json(200, st)
                except Exception:
                    self._send_json(200, {"ok": True, "online": False, "map": "", "mode": "", "max_players": 32, "players": []})
            else:
                self._send_json(200, {"ok": True, "online": False, "map": "", "mode": "", "max_players": 32, "players": []})
        elif path.endswith("/api/portal/leaderboard"):
            db = g_audio_dir.parent / "sqlite" / "sourcemod-local.sq3"
            rows = query_sqlite_readonly(
                db,
                "SELECT name, level, xp, credits, title, playtime_mins "
                "FROM forge_profiles WHERE name != '' ORDER BY level DESC, xp DESC LIMIT 50"
            )
            self._send_json(200, {"ok": True, "players": rows})
        elif path.endswith("/api/portal/blueprints"):
            db = g_audio_dir.parent / "sqlite" / "tf2sb_blueprints.sq3"
            bp_dir = g_audio_dir.parent / "TF2SBBlueprints"
            rows = query_sqlite_readonly(
                db,
                "SELECT id, map, title, author_name, prop_count, filename, downloads, upvotes, created_at "
                "FROM blueprints ORDER BY upvotes DESC, downloads DESC, id DESC LIMIT 60"
            )
            for row in rows:
                fn = row.get("filename") or ""
                row["preview"] = parse_blueprint_preview(bp_dir / fn) if fn else []
                row.pop("filename", None)
            self._send_json(200, {"ok": True, "blueprints": rows})
        elif path.endswith("/api/forge/recipes"):
            db = g_audio_dir.parent / "sqlite" / "sourcemod-local.sq3"
            rows = query_sqlite_readonly(
                db,
                "SELECT id, name, author_name, uses, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, "
                "blast_mult, proj_speed, kb_mode, lifesteal, onhit_effect, homing, spread_mult, no_falloff, "
                "pellets_mult, ability, melee_range, ammo_on_hit, spec_wepname, special_stat, proj_model, perk "
                "FROM weapon_forge_recipes ORDER BY uses DESC, id DESC LIMIT 100"
            )
            self._send_json(200, {"ok": True, "recipes": rows})
        else:
            self._send_json(200, {"service": "Forge Portal, DJ & Studio API", "ok": True})

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        length = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(min(length, 8192)) if length > 0 else b"{}"
        try:
            data = json.loads(raw.decode("utf-8") or "{}")
        except Exception:
            data = {}

        if path.endswith("/api/queue") or path == "/queue":
            query = str(data.get("query", "")).strip()
            requester = str(data.get("requester", "Web DJ")).strip() or "Web DJ"
            res = enqueue_or_play(query, requester)
            self._send_json(200 if res.get("ok") else 400, res)
        elif path.endswith("/api/skip") or path == "/skip":
            res = advance_queue()
            self._send_json(200, res)
        elif path.endswith("/api/stop") or path == "/stop":
            with g_lock:
                g_queue.clear()
                stop_active_stream_locked()
            status_file = g_audio_dir / "ready.status"
            status_file.write_text("STOPPED\n", encoding="utf-8")
            os.chmod(status_file, 0o644)
            self._send_json(200, {"ok": True})
        elif path.endswith("/api/remove") or path == "/remove":
            idx = int(data.get("index", -1))
            with g_lock:
                if 0 <= idx < len(g_queue):
                    g_queue.pop(idx)
                    write_queue_snapshot()
                    self._send_json(200, {"ok": True})
                    return
            self._send_json(400, {"ok": False, "error": "Invalid queue index."})
        elif path.endswith("/api/studio/link"):
            code = str(data.get("code", "")).strip()
            links_file = g_audio_dir.parent / "forge_studio" / "links.json"
            if not code or not links_file.exists():
                self._send_json(404, {"ok": False, "error": "Code not found. Type !link in TF2 chat!"})
                return
            try:
                links = json.loads(links_file.read_text(encoding="utf-8", errors="ignore") or "{}")
            except Exception:
                links = {}
            info = links.get(code)
            if not info:
                self._send_json(404, {"ok": False, "error": "Invalid or expired code. Type !link in TF2 chat!"})
                return
            self._send_json(200, {"ok": True, "player": info})
        elif path.endswith("/api/studio/equip"):
            code = str(data.get("code", "")).strip()
            class_id = int(data.get("classId", 1))
            slots = data.get("slots", [])
            studio_dir = g_audio_dir.parent / "forge_studio"
            links_file = studio_dir / "links.json"
            if not code or not links_file.exists():
                self._send_json(403, {"ok": False, "error": "Not linked! Type !link in TF2 chat first."})
                return
            try:
                links = json.loads(links_file.read_text(encoding="utf-8", errors="ignore") or "{}")
            except Exception:
                links = {}
            info = links.get(code)
            if not info or not info.get("steamid"):
                self._send_json(403, {"ok": False, "error": "Link code expired. Type !link in TF2 chat for a fresh code."})
                return

            slot_parts = []
            for s in range(3):
                item = slots[s] if (isinstance(slots, list) and s < len(slots) and isinstance(slots[s], dict)) else {}
                d = int(item.get("def", -1) or -1)
                u = int(item.get("unusual", -1) or -1)
                p1 = int(item.get("paint1", -1) or -1)
                p2 = int(item.get("paint2", -1) or -1)
                off = float(item.get("offset", 0.0) or 0.0)
                if off < -30.0: off = -30.0
                if off > 30.0: off = 30.0
                sty = int(item.get("style", -1) if item.get("style") is not None else -1)
                slot_parts.append(f"{d},{u},{p1},{p2},{off:.1f},{sty}")

            line = f"{info['steamid']}|{class_id}|" + "|".join(slot_parts) + "\n"
            studio_dir.mkdir(parents=True, exist_ok=True)
            q_file = studio_dir / "equip.queue"
            with q_file.open("a", encoding="utf-8") as qf:
                qf.write(line)
            os.chmod(q_file, 0o644)
            print(f"[ForgeStudio] Queued live equip for {info.get('name')} (class {class_id})", flush=True)
            self._send_json(200, {"ok": True, "name": info.get("name", "Player")})
        elif path.endswith("/api/forge/equip"):
            code = str(data.get("code", "")).strip()
            slot = int(data.get("slot", -1))
            rec = data.get("recipe", {})
            studio_dir = g_audio_dir.parent / "forge_studio"
            links_file = studio_dir / "links.json"
            if not code or not links_file.exists():
                self._send_json(403, {"ok": False, "error": "Not linked! Type !link in TF2 chat first."})
                return
            try:
                links = json.loads(links_file.read_text(encoding="utf-8", errors="ignore") or "{}")
            except Exception:
                links = {}
            info = links.get(code)
            if not info or not info.get("steamid"):
                self._send_json(403, {"ok": False, "error": "Link code expired. Type !link in TF2 chat for a fresh code."})
                return

            def fclamp(k, lo, hi, default):
                try:
                    v = float(rec.get(k, default))
                except Exception:
                    v = default
                return max(lo, min(hi, v))

            def iclamp(k, lo, hi, default):
                try:
                    v = int(rec.get(k, default))
                except Exception:
                    v = default
                return max(lo, min(hi, v))

            fields = [
                info["steamid"],
                str(max(-1, min(2, slot))),
                str(iclamp("proj_type", 0, 30, 0)),
                f"{fclamp('dmg_mult', 0.10, 3.0, 1.0):.2f}",
                f"{fclamp('fire_rate', 0.20, 3.0, 1.0):.2f}",
                f"{fclamp('clip_mult', 0.5, 5.0, 1.0):.2f}",
                f"{fclamp('reload_mult', 0.15, 3.0, 1.0):.2f}",
                f"{fclamp('blast_mult', 1.0, 2.5, 1.0):.2f}",
                f"{fclamp('proj_speed', 0.5, 2.5, 1.0):.2f}",
                str(iclamp("kb_mode", 0, 3, 0)),
                str(iclamp("lifesteal", 0, 50, 0)),
                str(iclamp("ammo_on_hit", 0, 50, 0)),
                str(iclamp("onhit_effect", 0, 6, 0)),
                "0",
                f"{fclamp('spread_mult', 0.0, 4.0, 1.0):.2f}",
                str(1 if rec.get("no_falloff") else 0),
                f"{fclamp('pellets_mult', 1.0, 3.0, 1.0):.2f}",
                str(iclamp("ability", 0, 4, 0)),
                f"{fclamp('melee_range', 1.0, 3.0, 1.0):.2f}",
                str(iclamp("perk", 0, 13, 0)),
                sanitize_text(str(rec.get("name", "Web Forge Weapon")), 48),
                str(iclamp("proj_model", 0, 7, 0)),
                f"{fclamp('special_stat', 1.0, 4.0, 1.0):.2f}",
            ]
            studio_dir.mkdir(parents=True, exist_ok=True)
            q_file = studio_dir / "forge_equip.queue"
            with q_file.open("a", encoding="utf-8") as qf:
                qf.write("|".join(fields) + "\n")
            os.chmod(q_file, 0o644)
            print(f"[ForgeWeapon] Queued live weapon equip for {info.get('name')}", flush=True)
            self._send_json(200, {"ok": True, "name": info.get("name", "Player")})
        else:
            self._send_json(404, {"ok": False, "error": "Not found"})


def start_api_server():
    server = ThreadingHTTPServer((API_HOST, API_PORT), DjApiHandler)
    print(f"[ForgeDJ] HTTP Queue API listening on http://{API_HOST}:{API_PORT}", flush=True)
    server.serve_forever()


def main() -> None:
    global g_audio_dir
    if len(sys.argv) < 2:
        print("Usage: forge_dj_daemon.py <path/to/addons/sourcemod/data/forge_audio>")
        sys.exit(1)

    g_audio_dir = Path(sys.argv[1])
    g_audio_dir.mkdir(parents=True, exist_ok=True)
    write_queue_snapshot()

    api_thread = threading.Thread(target=start_api_server, daemon=True)
    api_thread.start()

    trigger_file = g_audio_dir / "request.trigger"
    stop_file = g_audio_dir / "stop.trigger"
    next_file = g_audio_dir / "next.trigger"

    print(f"[ForgeDJ] Watching {g_audio_dir} (shared queue + progressive streaming) ...", flush=True)
    while True:
        try:
            if stop_file.exists():
                stop_file.unlink(missing_ok=True)
                with g_lock:
                    g_queue.clear()
                    stop_active_stream_locked()
                print("[ForgeDJ] Stopped & cleared queue via stop.trigger.", flush=True)
            if next_file.exists():
                next_file.unlink(missing_ok=True)
                print("[ForgeDJ] Advancing to next queued track...", flush=True)
                advance_queue()
            if trigger_file.exists():
                content = trigger_file.read_text(encoding="utf-8", errors="ignore").splitlines()
                trigger_file.unlink(missing_ok=True)
                if content and content[0].strip():
                    q = content[0].strip()
                    req = content[1].strip() if len(content) >= 2 and content[1].strip() else "Player"
                    enqueue_or_play(q, req)
        except Exception as exc:
            print(f"[ForgeDJ] Loop error: {exc}", flush=True)
        time.sleep(0.20)


if __name__ == "__main__":
    main()
