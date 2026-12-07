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
# Probe the installed app on the emulator: launch, then extract audio from a real TikTok link.
cd "$(dirname "$0")/../.."
LOG=log.txt
: > "$LOG"
say() { echo "$@" | tee -a "$LOG"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml >/dev/null 2>&1; }
shot() { adb exec-out screencap -p > "$1"; }
texts() { python3 -c "
import xml.etree.ElementTree as ET
try:
    r = ET.parse('ui.xml').getroot()
except Exception:
    print('(no dump)'); raise SystemExit
out = [n.get('text') for n in r.iter('node') if (n.get('text') or '').strip()]
print(' | '.join(out)[:900])
"; }
tapfind() { # $1 = regex on text/content-desc, or CLASS:EditText, or TEXTONLY:regex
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
  if [ -n "$xy" ]; then say "tap '$1' at $xy"; adb shell input tap $xy; return 0; fi
  say "NOT FOUND: $1"; return 1
}

adb wait-for-device
say "== android $(adb shell getprop ro.build.version.release | tr -d '\r') sdk $(adb shell getprop ro.build.version.sdk | tr -d '\r')"
if ! adb shell pm list packages | grep -q com.ahmed.audio_extractor; then
  for i in 1 2 3; do adb install -r -t video-to-audio.apk && break; sleep 10; done
fi
say "== packages: $(adb shell pm list packages | grep -i ahmed | tr -d '\r')"

say "== launch"
for i in 1 2 3 4 5; do
  adb shell am start -W -n com.ahmed.audio_extractor/.MainActivity 2>&1 | tr -d '\r' | tail -4 | tee -a "$LOG"
  sleep 6
  say "resumed: $(adb shell dumpsys activity activities | grep -E 'mResumedActivity|topResumedActivity' | head -2 | tr -d '\r')"
  dump
  if grep -q 'Extract audio' ui.xml; then say "app up on try $i"; break; fi
done
shot v3_launch.png
dump; say "== ui after launch: $(texts)"

say "== typing link"
tapfind 'CLASS:EditText'; sleep 1
adb shell input text "https://vt.tiktok.com/ZSsTJW3YR/"
sleep 2
adb shell input keyevent 4
sleep 1
dump; say "== ui with link: $(texts)"
shot v3_typed.png

say "== extract"
tapfind 'Extract audio'
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  sleep 10
  dump
  t=$(texts)
  say "t=$((i*10))s: $t"
  case "$t" in
    *"MB)"*) say "RESULT: audio file produced"; break ;;
    *"Failed"*|*"error"*|*"longer than"*|*"Could not"*|*"Timed out"*) say "RESULT: error shown"; break ;;
  esac
done
shot v3_extract_result.png
dump; say "== final ui: $(texts)"

say "== merge tab"
tapfind 'Merge'; sleep 2
dump; say "merge tab ui: $(texts)"
shot v3_merge_tab.png
say "== transcript tab"
tapfind 'Transcript'; sleep 2
dump; say "transcript tab ui: $(texts)"
shot v3_transcript_tab.png

say "== logcat"
adb logcat -d 2>/dev/null | grep -iE "audio_extractor|flutter|FATAL|libc |crash" | tail -120 >> "$LOG"
