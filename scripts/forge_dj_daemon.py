#!/usr/bin/env python3
"""
[AU] The Forge — Shared In-Game + Web YouTube/SoundCloud Opus DJ Daemon
- Progressive streaming: yt-dlp -o - | ffmpeg -> current.pcm (~2s startup for ANY length!)
- Shared server queue synced between TF2 (!dj / !queue / !skip / !stopmusic) and docs/radio.html
- Built-in CORS HTTP JSON API on 127.0.0.1:8765 (reverse-proxy via Nginx/Caddy at https://monkemusic.duckdns.org)

Zero pip dependencies — requires only python3, yt-dlp, and ffmpeg on the VPS host.
"""

import json
import os
import re
import sqlite3
import sys
import time
import threading
import subprocess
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
        elif is_yt_id:
            ok, vid_id, msg, _ = try_start_stream(f"https://www.youtube.com/watch?v={raw}", has_cookies)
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


def parse_blueprint_preview(bp_file: Path, max_pts: int = 220) -> list:
    """Parse a .tf2sb file into normalized 3D preview blocks [[nx, ny, nz, scale, r, g, b], ...]."""
    if not bp_file.exists():
        return []
    raw_pts = []
    try:
        for line in bp_file.read_text(encoding="utf-8", errors="ignore").splitlines():
            parts = line.strip().split(" ")
            if len(parts) < 14:
                continue
            try:
                x = float(parts[3])
                y = float(parts[4])
                z = float(parts[5])
                sc = float(parts[10])
                r = max(0, min(255, int(parts[11])))
                g = max(0, min(255, int(parts[12])))
                b = max(0, min(255, int(parts[13])))
                if sc <= 0.05 or sc > 10.0:
                    sc = 1.0
                raw_pts.append((x, y, z, sc, r, g, b))
            except ValueError:
                continue
    except Exception:
        return []

    if not raw_pts:
        return []

    # Subsample evenly if huge build so browser 3D canvas stays 60 FPS
    if len(raw_pts) > max_pts:
        step = len(raw_pts) / float(max_pts)
        raw_pts = [raw_pts[int(i * step)] for i in range(max_pts)]

    xs = [p[0] for p in raw_pts]
    ys = [p[1] for p in raw_pts]
    zs = [p[2] for p in raw_pts]
    cx = (min(xs) + max(xs)) * 0.5
    cy = (min(ys) + max(ys)) * 0.5
    cz = (min(zs) + max(zs)) * 0.5
    span = max(max(xs) - min(xs), max(ys) - min(ys), max(zs) - min(zs), 1.0)
    half = span * 0.5

    out = []
    for x, y, z, sc, r, g, b in raw_pts:
        out.append([
            round((x - cx) / half, 3),
            round((y - cy) / half, 3),
            round((z - cz) / half, 3),
            round(sc, 2),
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
                f"{fclamp('dmg_mult', 0.25, 4.0, 1.0):.2f}",
                f"{fclamp('fire_rate', 0.20, 3.0, 1.0):.2f}",
                f"{fclamp('clip_mult', 0.5, 5.0, 1.0):.2f}",
                f"{fclamp('reload_mult', 0.25, 2.0, 1.0):.2f}",
                f"{fclamp('blast_mult', 0.5, 3.0, 1.0):.2f}",
                f"{fclamp('proj_speed', 0.5, 3.0, 1.0):.2f}",
                str(iclamp("kb_mode", 0, 3, 0)),
                str(iclamp("lifesteal", 0, 50, 0)),
                str(iclamp("ammo_on_hit", 0, 50, 0)),
                str(iclamp("onhit_effect", 0, 6, 0)),
                str(1 if rec.get("homing") else 0),
                f"{fclamp('spread_mult', 0.0, 2.5, 1.0):.2f}",
                str(1 if rec.get("no_falloff") else 0),
                f"{fclamp('pellets_mult', 1.0, 4.0, 1.0):.2f}",
                str(iclamp("ability", 0, 4, 0)),
                f"{fclamp('melee_range', 1.0, 3.0, 1.0):.2f}",
                str(iclamp("perk", 0, 9, 0)),
                sanitize_text(str(rec.get("name", "Web Forge Weapon")), 48),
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
