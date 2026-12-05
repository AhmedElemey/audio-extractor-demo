#!/bin/bash
# Drives the installed app on the emulator and takes screenshots with the emulator's screencap.
cd "$(dirname "$0")/../.."
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml >/dev/null 2>&1; }
tapfind() { # $1 = python regex on text/content-desc, or CLASS:EditText
  dump
  xy=$(python3 - "$1" <<'PY'
import re, sys, xml.etree.ElementTree as ET
pat = sys.argv[1]
try:
    root = ET.parse('ui.xml').getroot()
except Exception:
    sys.exit()
for n in root.iter('node'):
    t = (n.get('text') or '') + ' ' + (n.get('content-desc') or '')
    ok = (n.get('class') or '').endswith('EditText') if pat.startswith('CLASS:') else re.search(pat, t, re.I)
    if ok:
        m = re.findall(r'\d+', n.get('bounds'))
        x1, y1, x2, y2 = map(int, m)
        print((x1 + x2) // 2, (y1 + y2) // 2)
        break
PY
)
  if [ -n "$xy" ]; then echo "tap '$1' at $xy"; adb shell input tap $xy; return 0; fi
  echo "NOT FOUND: $1"; cp ui.xml "v3_notfound_$(echo "$1" | tr -dc 'A-Za-z').xml" 2>/dev/null; return 1
}
shot() { adb exec-out screencap -p > "$1"; }

ffmpeg -y -loglevel error -f lavfi -i testsrc=d=6:s=320x240:r=24 -c:v libx264 -pix_fmt yuv420p test_video.mp4
ffmpeg -y -loglevel error -f lavfi -i sine=f=500:d=4 test_audio.mp3
adb push test_video.mp4 /sdcard/Download/test_video.mp4
adb push test_audio.mp3 /sdcard/Download/test_audio.mp3
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/test_video.mp4 >/dev/null
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/test_audio.mp3 >/dev/null

adb shell monkey -p com.ahmed.audio_extractor -c android.intent.category.LAUNCHER 1
sleep 10
tapfind 'CLASS:EditText'; sleep 1
adb shell input text "https://www.facebook.com/facebook/videos/10153231379946729/"
sleep 1
shot v3_1_extract.png

pick() { # $1 button text, $2 file name
  tapfind "$1"; sleep 3
  tapfind '^ALLOW\s*$' && sleep 3
  shot "v3_debug_picker_$2.png"
  tapfind "$2" || { tapfind 'Show roots|Open drawer|Navigate up' ; sleep 1; tapfind 'Downloads'; sleep 2; tapfind "$2"; }
  sleep 2
  adb shell input keyevent 66
  sleep 3
}
tapfind 'Merge'; sleep 2
pick 'Pick video' test_video.mp4
shot v3_debug_after_video.png
pick 'Pick audio' test_audio.mp3
shot v3_2_merge.png

tapfind 'Transcript'; sleep 2
tapfind 'CLASS:EditText'; sleep 1
adb shell input text "https://www.facebook.com/facebook/videos/10153231379946729/"
sleep 1
shot v3_3_captions.png
adb logcat -d -s flutter AndroidRuntime > log.txt
