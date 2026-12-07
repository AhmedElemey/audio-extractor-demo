import cgi, os, re, shutil, subprocess, tempfile, threading, ipaddress, socket, json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

PORT = int(os.environ.get("PORT", "8080"))
MAX_MIN = int(os.environ.get("MAX_MINUTES", "20"))
SLOTS = threading.Semaphore(2)
FORMATS = {"mp3": ("mp3", "audio/mpeg"), "m4a": ("m4a", "audio/mp4"), "wav": ("wav", "audio/wav")}

# TikTok lists the post's music track as its own audio-only stream. That track is not the
# sound of the video: for a post with a voice-over it is only the background music. So for
# these hosts take the muxed video stream and pull its audio out, which is what plays in the
# video. Other sites keep the plain best-audio pick.
MUXED_HOSTS = ("tiktok.com", "douyin.com")

def fmt_args(url):
    h = (urlparse(url).hostname or "").lower()
    if any(h == d or h.endswith("." + d) for d in MUXED_HOSTS):
        return ["-f", "b/best"]
    return []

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
               *fmt_args(url),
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


import urllib.request, uuid
GROQ_KEY = os.environ.get("GROQ_API_KEY", "")

def transcribe(url, lang, words=False, max_s=None):
    d = tempfile.mkdtemp()
    try:
        out = os.path.join(d, "a.%(ext)s")
        cmd = ["yt-dlp", "--no-playlist", "--no-warnings", "--max-filesize", "300M",
               *fmt_args(url),
               "--match-filter", f"duration<={max_s or MAX_MIN*60}", "-x", "--audio-format", "mp3",
               "--postprocessor-args", "ffmpeg:-ac 1 -ar 16000 -b:a 32k", "-o", out, url]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=240, cwd=d)
        p = os.path.join(d, "a.mp3")
        if r.returncode != 0 or not os.path.exists(p):
            err = [l for l in (r.stderr or "").splitlines() if l.startswith("ERROR")]
            msg = err[-1].replace("ERROR: ", "") if err else "Could not get audio from this link"
            if "does not pass filter" in r.stdout + r.stderr:
                msg = f"Video is longer than {int((max_s or MAX_MIN*60)/60)} minutes"
            return None, msg[:300]
        audio = open(p, "rb").read()
        if len(audio) > 24 * 1024 * 1024:
            return None, "Audio too large to transcribe"
        b = uuid.uuid4().hex
        parts = []
        fields = {"model": "whisper-large-v3", "response_format": "verbose_json" if words else "json", "temperature": "0"}
        if words:
            fields["timestamp_granularities[]"] = "word"
        if lang and lang != "auto":
            fields["language"] = lang
        if lang == "ar":
            fields["prompt"] = "تفريغ كلام بالعامية المصرية والفصحى."
        for k, v in fields.items():
            parts.append(f'--{b}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode())
        parts.append(f'--{b}\r\nContent-Disposition: form-data; name="file"; filename="a.mp3"\r\nContent-Type: audio/mpeg\r\n\r\n'.encode() + audio + b"\r\n")
        parts.append(f"--{b}--\r\n".encode())
        req = urllib.request.Request("https://api.groq.com/openai/v1/audio/transcriptions", data=b"".join(parts),
            headers={"Authorization": "Bearer " + GROQ_KEY, "Content-Type": "multipart/form-data; boundary=" + b, "User-Agent": "audio-extractor/1.0"})
        try:
            with urllib.request.urlopen(req, timeout=200) as resp:
                j = json.loads(resp.read())
                return ((j.get("text", ""), j.get("words") or []) if words else j.get("text", "")), None
        except urllib.error.HTTPError as e:
            body = e.read().decode("utf-8", "ignore")
            if e.code == 429: return None, "Transcription limit reached, try again later"
            return None, "Transcription failed (%d)" % e.code
    except subprocess.TimeoutExpired:
        return None, "Timed out"
    finally:
        shutil.rmtree(d, ignore_errors=True)

import capgen as captions, time
JOBS = {}
RENDER = threading.Semaphore(1)
CAP_MAX_S = 120

def run_job(jid, url, credit, lang):
    j = JOBS[jid]
    d = tempfile.mkdtemp()
    try:
        j["stage"] = "transcribing"
        res, err = transcribe(url, lang, words=True, max_s=CAP_MAX_S)
        if err: j.update(status="error", error=err); return
        text, words = res
        if not words: j.update(status="error", error="No speech found"); return
        j["text"] = text
        j["stage"] = "rendering"
        out = os.path.join(d, "captions.mp4")
        ok, e = captions.render(words, credit, out, d)
        if not ok: j.update(status="error", error="Rendering failed"); return
        j["data"] = open(out, "rb").read()
        j["status"] = "done"
    except Exception as ex:
        j.update(status="error", error="Unexpected error")
    finally:
        shutil.rmtree(d, ignore_errors=True)
        RENDER.release()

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
        if urlparse(self.path).path == "/api/captions":
            n = int(self.headers.get("Content-Length") or 0)
            try: body = json.loads(self.rfile.read(min(n, 10000)) or b"{}")
            except Exception: return self.send(400, b'{"error":"bad request"}')
            url = str(body.get("url", "")).strip(); credit = str(body.get("credit", ""))[:120]; lang = str(body.get("lang", "ar"))
            if not GROQ_KEY: return self.send(503, b'{"error":"Transcription is not set up on the server yet"}')
            if not safe_url(url): return self.send(400, b'{"error":"Enter a valid public video link"}')
            if not RENDER.acquire(blocking=False): return self.send(429, b'{"error":"Another video is being made, try again in a few minutes"}')
            for k in [k for k, v in JOBS.items() if time.time() - v["t"] > 1800]: JOBS.pop(k, None)
            jid = uuid.uuid4().hex[:12]
            JOBS[jid] = {"status": "running", "stage": "starting", "t": time.time()}
            threading.Thread(target=run_job, args=(jid, url, credit, lang), daemon=True).start()
            return self.send(200, json.dumps({"id": jid}).encode())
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
        if u.path == "/api/job":
            j = JOBS.get((q.get("id") or [""])[0])
            if not j: return self.send(404, b'{"error":"unknown job"}')
            return self.send(200, json.dumps({"status": j["status"], "stage": j.get("stage"), "error": j.get("error"), "text": j.get("text")}, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8")
        if u.path == "/api/job/file":
            j = JOBS.get((q.get("id") or [""])[0])
            if not j or j["status"] != "done": return self.send(404, b'{"error":"not ready"}')
            return self.send(200, j["data"], "video/mp4", {"Content-Disposition": 'attachment; filename="captions.mp4"'})
        if u.path == "/api/transcribe":
            url = (q.get("url") or [""])[0].strip(); lang = (q.get("lang") or ["ar"])[0]
            if not GROQ_KEY: return self.send(503, b'{"error":"Transcription is not set up on the server yet"}')
            if not safe_url(url): return self.send(400, b'{"error":"Enter a valid public video link"}')
            if not SLOTS.acquire(blocking=False): return self.send(429, b'{"error":"Busy, try again in a minute"}')
            try:
                text, err = transcribe(url, lang)
            finally:
                SLOTS.release()
            if err: return self.send(422, json.dumps({"error": err}).encode())
            return self.send(200, json.dumps({"text": text}, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8")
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
