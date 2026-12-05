#!/bin/bash
# Drives the installed app on the emulator and takes screenshots with the emulator's screencap.
cd "$(dirname "$0")/../.."
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml >/dev/null 2>&1; }
tapfind() { # $1 = python regex on text/content-desc, or CLASS:EditText
  dump
  xy=$(python3 - "$1" <<'PY'
# Drives the installed app on the emulator and takes screenshots with the emulator's screencap.
cd "$(dirname "$0")/../.."
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml >/dev/null 2>&1; }
tapfind() { # $1 = python regex on text/content-desc, or CLASS:EditText
  dump
# Drives the installed app on the emulator and takes screenshots with the emulator's screencap.
cd "$(dirname "$0")/../.."
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml >/dev/null 2>&1; }
tapfind() { # $1 = python regex on text/content-desc, or CLASS:EditText
  dump
  xy=$(python3 - "$1" <<'PY'
import re, sys, xml.etree.ElementTree as ET
# Drives the installed app on the emulator and takes screenshots with the emulator's screencap.
cd "$(dirname "$0")/../.."
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml >/dev/null 2>&1; }
tapfind() { # $1 = python regex on text/content-desc, or CLASS:EditText
  dump
  xy=$(python3 - "$1" <<'PY'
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
    if pat.startswith('CLASS:'):
        ok = (n.get('class') or '').endswith('EditText')
    elif pat.startswith('TEXTONLY:'):
        ok = (n.get('class') or '').endswith('TextView') and re.search(pat[9:], n.get('text') or '', re.I)
    else:
        ok = re.search(pat, t, re.I)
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
inapp() { # 0 when the app window is in front
  dump
  if grep -q 'Preview the file' ui.xml; then return 1; fi
  if grep -q 'Extract audio\|Pick video\|Pick audio\|Merge into new video' ui.xml; then return 0; fi
  return 1
}
confirm() { tapfind '^(Open|Select|Done|Add|OK)$' && sleep 3; return 0; }

# The runner's first install can fail silently; make sure the app is really there.
adb wait-for-device
: > log.txt
if ! adb shell pm list packages | grep -q com.ahmed.audio_extractor; then
  for i in 1 2 3; do
    adb install -r -t video-to-audio.apk && break
    sleep 10
  done
fi
echo "installed:" >> log.txt
adb shell pm list packages | grep -i ahmed >> log.txt 2>&1
if ! adb shell pm list packages | grep -q com.ahmed.audio_extractor; then
  echo "APP NOT INSTALLED"; shot v3_debug_notinstalled.png; exit 1
fi

ffmpeg -y -loglevel error -f lavfi -i testsrc=d=6:s=320x240:r=24 -c:v libx264 -pix_fmt yuv420p test_video.mp4
ffmpeg -y -loglevel error -f lavfi -i sine=f=500:d=4 test_audio.mp3
adb push test_video.mp4 /sdcard/Download/test_video.mp4
adb push test_audio.mp3 /sdcard/Download/test_audio.mp3
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/test_video.mp4 >/dev/null
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/test_audio.mp3 >/dev/null

launch() { # bring the app to the front, retrying while the emulator settles
  for i in 1 2 3 4 5 6; do
    adb shell monkey -p com.ahmed.audio_extractor -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
    adb shell am start -W -n com.ahmed.audio_extractor/.MainActivity >/dev/null 2>&1
    sleep 8
    dump
    if grep -q 'Extract audio' ui.xml; then echo "app up on try $i"; return 0; fi
  done
  echo "APP DID NOT START"
  shot v3_debug_launch_fail.png
  return 1
}
launch || exit 1
tapfind 'CLASS:EditText'; sleep 1
adb shell input text "https://www.facebook.com/facebook/videos/10153231379946729/"
sleep 1
adb shell input keyevent 4   # close the keyboard
sleep 2
shot v3_1_extract.png

pick() { # $1 button text, $2 file name
  tapfind "$1"; sleep 4
  tapfind '^ALLOW\s*$' && sleep 3
  tapfind 'Show roots'; sleep 3
  tapfind '^Downloads$' || { sleep 3; tapfind '^Downloads$'; }
  sleep 3
  shot "v3_debug_list_$2.png"
  tapfind "TEXTONLY:$2" || tapfind "Preview the file $2" || tapfind "$2"
  sleep 3
  shot "v3_debug_sel_$2.png"
  if ! inapp; then
    echo "second tap on $2"
    tapfind "TEXTONLY:$2"; sleep 3
  fi
  if ! inapp; then confirm; fi
  if ! inapp; then
    echo "PICKER STILL OPEN after $2"
    cp ui.xml "v3_picker_$2.xml"
    for i in 1 2 3; do adb shell input keyevent 4; sleep 2; inapp && break; done
  fi
}

tapfind 'Merge'; sleep 3
pick 'Pick video' test_video.mp4
shot v3_debug_after_video.png
pick 'Pick audio' test_audio.mp3
sleep 2
shot v3_2_merge.png

# If both files were picked, run a merge from the app for end-to-end proof.
if ! grep -q 'Pick video' ui.xml && ! grep -q 'Pick audio' ui.xml; then
  tapfind 'Merge into new video'; sleep 75
  shot v3_4_merge_result.png
fi

if ! inapp; then adb shell input keyevent 4; sleep 2; fi
tapfind 'Transcript'; sleep 3
tapfind 'CLASS:EditText'; sleep 1
adb shell input text "https://www.facebook.com/facebook/videos/10153231379946729/"
sleep 1
adb shell input keyevent 4
sleep 2
shot v3_3_captions.png
adb logcat -d -s flutter AndroidRuntime >> log.txt
