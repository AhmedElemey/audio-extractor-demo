import cgi, os, re, shutil, subprocess, tempfile, threading, ipaddress, socket, json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

PORT = int(os.environ.get("PORT", "8080"))
MAX_MIN = int(os.environ.get("MAX_MINUTES", "20"))
SLOTS = threading.Semaphore(2)
FORMATS = {"mp3": ("mp3", "audio/mpeg"), "m4a": ("m4a", "audio/mp4"), "wav": ("wav", "audio/wav")}

def safe_url(u):
    p = urlparse(u)
    if p.scheme not in ("http", "https") or not p.hostname:
        return False
    try:
        for info in socket.getaddrinfo(p.hostname, None):
            ip = ipaddress.ip_address(info[4][0])
            if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved:
                return False
    except Exception:
        return False
    return True

def extract(url, fmt):
    d = tempfile.mkdtemp()
    try:
        out = os.path.join(d, "audio.%(ext)s")
        cmd = ["yt-dlp", "--no-playlist", "--no-warnings", "--max-filesize", "300M",
               "--match-filter", f"duration<={MAX_MIN*60}", "-x", "--audio-format", fmt,
               "--audio-quality", "0", "--restrict-filenames", "--print", "after_move:title",
               "-o", out, url]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=240, cwd=d)
        files = [f for f in os.listdir(d) if f.startswith("audio.")]
        if r.returncode != 0 or not files:
            err = [l for l in (r.stderr or "").splitlines() if l.startswith("ERROR")]
            msg = err[-1].replace("ERROR: ", "") if err else "Could not get audio from this link"
            if "does not pass filter" in r.stdout + r.stderr:
                msg = f"Video is longer than {MAX_MIN} minutes"
            return None, None, msg[:300]
        title = (r.stdout.strip().splitlines() or ["audio"])[-1]
        with open(os.path.join(d, files[0]), "rb") as f:
            return f.read(), title, None
    except subprocess.TimeoutExpired:
        return None, None, "Timed out"
    finally:
        shutil.rmtree(d, ignore_errors=True)


MAX_UP = 100 * 1024 * 1024

def merge(vpath, apath, d):
    out = os.path.join(d, "merged.mp4")
    base = ["ffmpeg", "-y", "-loglevel", "error", "-i", vpath, "-i", apath, "-map", "0:v:0", "-map", "1:a:0", "-shortest"]
    tail = ["-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", out]
    for venc in (["-c:v", "copy"], ["-c:v", "libx264", "-preset", "ultrafast", "-crf", "28", "-vf", "scale='min(1280,iw)':-2"]):
        r = subprocess.run(base + venc + tail, capture_output=True, text=True, timeout=280)
        if r.returncode == 0 and os.path.exists(out):
            return out, None
    return None, "Could not merge these files (check the video has a picture and the audio is valid)"

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body, ctype="application/json", extra=None):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(body)
    def do_OPTIONS(self): self.send(204, b"")
    def do_POST(self):
        if urlparse(self.path).path != "/api/merge":
            return self.send(404, b'{"error":"not found"}')
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0 or n > MAX_UP + 1024 * 1024:
            return self.send(413, b'{"error":"Files too large. Max 100 MB total"}')
        if not SLOTS.acquire(blocking=False): return self.send(429, b'{"error":"Busy, try again in a minute"}')
        d = tempfile.mkdtemp()
        try:
            form = cgi.FieldStorage(fp=self.rfile, headers=self.headers, environ={"REQUEST_METHOD": "POST", "CONTENT_TYPE": self.headers["Content-Type"], "CONTENT_LENGTH": str(n)})
            if "video" not in form or "audio" not in form or not form["video"].filename or not form["audio"].filename:
                return self.send(400, b'{"error":"Send a video file and an audio file"}')
            paths = {}
            for k in ("video", "audio"):
                p = os.path.join(d, k + ".bin")
                with open(p, "wb") as f: shutil.copyfileobj(form[k].file, f)
                paths[k] = p
            out, err = merge(paths["video"], paths["audio"], d)
            if err: return self.send(422, json.dumps({"error": err}).encode())
            data = open(out, "rb").read()
            return self.send(200, data, "video/mp4", {"Content-Disposition": 'attachment; filename="merged.mp4"', "Access-Control-Expose-Headers": "Content-Disposition"})
        except subprocess.TimeoutExpired:
            return self.send(422, b'{"error":"Timed out. Try a shorter or smaller video"}')
        finally:
            SLOTS.release(); shutil.rmtree(d, ignore_errors=True)
    def do_GET(self):
        u = urlparse(self.path); q = parse_qs(u.query)
        if u.path == "/":
            return self.send(200, open(os.path.join(os.path.dirname(__file__), "index.html"), "rb").read(), "text/html; charset=utf-8")
        if u.path == "/health":
            return self.send(200, b'{"ok":true}')
        if u.path == "/api/audio":
            url = (q.get("url") or [""])[0].strip(); fmt = (q.get("format") or ["mp3"])[0]
            if fmt not in FORMATS: return self.send(400, b'{"error":"format must be mp3, m4a or wav"}')
            if not safe_url(url): return self.send(400, b'{"error":"Enter a valid public video link"}')
            if not SLOTS.acquire(blocking=False): return self.send(429, b'{"error":"Busy, try again in a minute"}')
            try:
                data, title, err = extract(url, FORMATS[fmt][0])
            finally:
                SLOTS.release()
            if err: return self.send(422, json.dumps({"error": err}).encode())
            name = re.sub(r"[^A-Za-z0-9_.-]+", "_", title)[:60] or "audio"
            return self.send(200, data, FORMATS[fmt][1], {"Content-Disposition": f'attachment; filename="{name}.{fmt}"', "Access-Control-Expose-Headers": "Content-Disposition"})
        self.send(404, b'{"error":"not found"}')

if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
