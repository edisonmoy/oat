#!/bin/bash
# Screenshots of Oat's main pages, in light and dark mode, with demo data.
#   scripts/ui-screenshots.sh path/to/Oat.app out-dir
set -uo pipefail
app="$1"
out="$2"
mkdir -p "$out"
OAT_HOME="$(mktemp -d)"
export OAT_HOME
"$app/Contents/MacOS/oatctl" seed-demo

for look in light dark; do
  for page in home meeting transcript chat connect; do
    dark=NO
    [ "$look" = dark ] && dark=YES
    "$app/Contents/MacOS/Oat" -OatScreenshot "$page" -OatScreenshotDark "$dark" \
      -ApplePersistenceIgnoreState YES > /dev/null 2>&1 &
    pid=$!
    sleep 8
    osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '"$pid"') to true' 2>/dev/null
    sleep 1
    screencapture -x "$out/$page-$look.png"
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    sleep 1
  done
done
ls -l "$out"
