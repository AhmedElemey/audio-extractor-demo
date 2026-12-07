#!/bin/bash
# Probe the app on the emulator: launch it, extract audio from a real TikTok link, then open the other tabs.
cd "$(dirname "$0")/../.."
LOG=log.txt
: > "$LOG"
say() { echo "$@" | tee -a "$LOG"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml >/dev/null 2>&1; }
ui() { grep -o 'text="[^"]*"' ui.xml 2>/dev/null | sed 's/text="//;s/"$//' | grep -v '^$' | tr '\n' '|' | cut -c1-800; }
shot() { adb exec-out screencap -p > "$1"; }
tap() { adb shell input tap "$1" "$2"; say "tap $1 $2"; }

adb wait-for-device
say "== packages: $(adb shell pm list packages | grep -i ahmed | tr -d '\r')"
adb shell am start -W -n com.ahmed.audio_extractor/.MainActivity 2>&1 | tr -d '\r' | tail -3 | tee -a "$LOG"
sleep 10
dump
say "== launch: $(ui)"
shot v3_launch.png

tap 160 205
sleep 2
adb shell input text "https://vt.tiktok.com/ZSsTJW3YR/"
sleep 2
adb shell input keyevent 4
sleep 2
dump
say "== typed: $(ui)"
shot v3_typed.png

tap 160 321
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

tap 120 140
sleep 2
dump
say "== merge tab: $(ui)"
shot v3_merge_tab.png

tap 215 140
sleep 2
dump
say "== transcript tab: $(ui)"
shot v3_transcript_tab.png

adb logcat -d 2>/dev/null | grep -iE "audio_extractor|flutter|FATAL" | tail -60 >> "$LOG"
say "== done"
