#!/bin/bash
# Probe the app on the emulator: launch it, extract audio from a real TikTok link, then open the other tabs.
cd "$(dirname "$0")/../.."
LOG=log.txt
: > "$LOG"
say() { echo "$@" | tee -a "$LOG"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml >/dev/null 2>&1; }
ui() { grep -o 'text="[^"]*"' ui.xml 2>/dev/null | sed 's/text="//;s/"$//' | grep -v '^$' | tr '\n' '|' | cut -c1-700; }
shot() { adb exec-out screencap -p > "$1"; }
tapxy() { adb shell input tap "$1" "$2"; say "tap $1 $2"; }
findxy() {
  dump
  python3 - "$1" <<'PY'
import re, sys, xml.etree.ElementTree as ET
pat = sys.argv[1]
try:
    root = ET.parse('ui.xml').getroot()
except Exception:
    sys.exit()
for n in root.iter('node'):
    if pat == 'EDIT':
        ok = (n.get('class') or '').endswith('EditText')
    else:
        ok = re.search(pat, (n.get('text') or '') + ' ' + (n.get('content-desc') or ''), re.I)
    if ok:
        b = list(map(int, re.findall(r'\d+', n.get('bounds'))))
        print((b[0] + b[2]) // 2, (b[1] + b[3]) // 2)
        break
PY
}
tapf() {
  xy=$(findxy "$1")
  if [ -n "$xy" ]; then tapxy $xy; else say "NOT FOUND: $1"; return 1; fi
}

adb wait-for-device
say "== packages: $(adb shell pm list packages | grep -i ahmed | tr -d '\r')"
for i in 1 2 3; do
  adb shell am start -W -n com.ahmed.audio_extractor/.MainActivity 2>&1 | tr -d '\r' | tail -2 | tee -a "$LOG"
  sleep 8
  dump
  if grep -q 'Extract audio' ui.xml; then say "app up on try $i"; break; fi
done
shot v3_launch.png
say "== launch: $(ui)"

tapf 'EDIT'
sleep 2
adb shell input text "https://vt.tiktok.com/ZSsTJW3YR/"
sleep 2
for k in 1 2 3; do
  dump
  if grep -q 'Extract audio' ui.xml; then say "keyboard closed on try $k"; break; fi
  adb shell input keyevent 4
  sleep 2
done
dump
say "== typed: $(ui)"
shot v3_typed.png

tapf 'Extract audio'
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  sleep 10
  dump
  t=$(ui)
  say "t=$((i * 10))s: $t"
  case "$t" in
    *"MB)"*) say "RESULT: audio file produced"; break ;;
    *Failed* | *rror* | *longer* | *Timed*) say "RESULT: error shown"; break ;;
  esac
done
shot v3_extract_result.png
say "== result: $(ui)"

tapf 'Merge'
sleep 2
dump
say "== merge tab: $(ui)"
shot v3_merge_tab.png

tapf 'Transcript'
sleep 2
dump
say "== transcript tab: $(ui)"
shot v3_transcript_tab.png

adb logcat -d 2>/dev/null | grep -iE "audio_extractor|flutter|FATAL" | tail -80 >> "$LOG"
say "== done"
