# Audio extractor
Paste a video link, get an audio file (mp3/m4a/wav). Uses yt-dlp + ffmpeg.
Run: `pip install yt-dlp` (and ffmpeg), then `python app.py` and open http://localhost:8080
API: `GET /api/audio?url=<video link>&format=mp3|m4a|wav`
Use only on content you own or have permission to use.
