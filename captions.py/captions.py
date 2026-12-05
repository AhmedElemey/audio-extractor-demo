import os, subprocess

W, H = 540, 960

def _t(s):
    cs = int(round(s * 100))
    return "%d:%02d:%02d.%02d" % (cs // 360000, cs // 6000 % 60, cs // 100 % 60, cs % 100)

def _clean(w):
    return w.replace("{", "").replace("}", "").replace("\\", "").replace("\n", " ").strip()

def build_ass(words, credit, per=4):
    words = [(max(0.0, float(w["start"])), float(w["end"]), _clean(w["word"])) for w in words if _clean(w["word"])]
    end_all = words[-1][1] + 1.0 if words else 1.0
    head = f"""[Script Info]
ScriptType: v4.00+
PlayResX: {W}
PlayResY: {H}
WrapStyle: 0

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Main,Noto Sans Arabic,70,&H004AB9E0,&H00FFFFFF,&H00202020,&H80000000,1,0,0,0,100,100,0,0,1,3,2,5,40,40,40,1
Style: Credit,Noto Sans Arabic,30,&H00FFFFFF,&H00FFFFFF,&H00202020,&H00000000,0,0,0,0,100,100,0,0,1,1,0,2,30,30,60,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
"""
    ev = []
    if credit:
        ev.append(f"Dialogue: 0,{_t(0)},{_t(end_all)},Credit,,0,0,0,,\u202b{_clean(credit)}\u202c")
    GOLD, WHITE = "&H004AB9E0&", "&H00FFFFFF&"
    rtl = any("\u0590" <= c <= "\u08ff" for _, _, w in words for c in w)
    chunks = [words[i:i + per] for i in range(0, len(words), per)]
    for i, ch in enumerate(chunks):
        chunk_end = chunks[i + 1][0][0] if i + 1 < len(chunks) else ch[-1][1] + 0.6
        chunk_end = max(chunk_end, ch[-1][1])
        for k, (ws, we, w) in enumerate(ch):
            st = ws
            en = ch[k + 1][0] if k + 1 < len(ch) else chunk_end
            en = max(en, st + 0.05)
            parts = []
            for m, (_, _, ww) in enumerate(ch):
                if m < k:
                    tag = "{\\1c%s\\fscx100\\fscy100}" % GOLD
                elif m == k:
                    tag = "{\\1c%s\\fscx118\\fscy118\\t(0,120,\\fscx100\\fscy100)}" % GOLD
                else:
                    tag = "{\\1c%s\\fscx100\\fscy100}" % WHITE
                parts.append(tag + ww)
            if rtl:
                parts.reverse()
            fade = "{\\fad(60,0)}" if k == 0 else ""
            ev.append(f"Dialogue: 1,{_t(st)},{_t(en)},Main,,0,0,0,,{fade}" + " ".join(parts))
    return head + "\n".join(ev) + "\n", end_all

def render(words, credit, out_path, workdir):
    ass, dur = build_ass(words, credit)
    ap = os.path.join(workdir, "c.ass")
    open(ap, "w", encoding="utf-8").write(ass)
    cmd = ["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i",
           f"gradients=s={W}x{H}:c0=0x0f3d2e:c1=0x1f6f54:c2=0x3b2a6b:nb_colors=3:speed=0.04:d={dur:.2f}:r=15",
           "-vf", "ass=c.ass", "-c:v", "libx264", "-preset", "ultrafast", "-crf", "27",
           "-pix_fmt", "yuv420p", "-an", "-movflags", "+faststart", out_path]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=900, cwd=workdir)
    return r.returncode == 0 and os.path.exists(out_path), r.stderr[-300:]
