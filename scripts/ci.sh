#!/usr/bin/env bash
# What CI runs (.oarbank/ci.toml). The same commands work on your own Mac:
#
#   scripts/ci.sh test      build everything and run the tests
#   scripts/ci.sh app       build dist/Sauber.app and leave only what the screens need
#                           (deletes .build when it runs in CI)
#   scripts/ci.sh screens   draw every screen with the built app and check the pictures
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Ends tests that have been silent for 40 seconds (all of them together take about ten) and
# shows where they are stuck. Oarbank restarts a job that is idle for a minute, again and
# again, so without this a stuck test would never be reported.
end_stuck_tests() {
  local log="$1" quiet=0 size=0 now pid
  while sleep 5; do
    now="$(stat -f %z "$log")"
    if [ "$now" != "$size" ]; then size="$now" quiet=0; else quiet=$((quiet + 5)); fi
    [ "$quiet" -lt 40 ] && continue
    for pid in $(pgrep -U "$(id -u)" -f "^[^ ]*/swiftpm-testing-helper .*$ROOT/" || true); do
      echo "error: the tests are stuck: nothing for $quiet seconds" >>"$log.stuck"
      sample "$pid" 1 -mayDie 2>/dev/null | grep -E "Sauber" | sed -E 's/^[ +!:|]*//' |
        grep -v "^0x" | awk '!seen[$0]++' | cut -c1-220 | head -40 >>"$log.stuck" || true
      kill -9 "$pid" 2>/dev/null || true
    done
    quiet=0
  done
}

run_tests() {
  for f in scripts/*.sh; do bash -n "$f"; done
  swift --version
  swift build --build-tests
  local log watcher status=0
  log="$(mktemp -t sauber-tests)"
  end_stuck_tests "$log" &
  watcher=$!
  swift test --skip-build 2>&1 | tee "$log" || status=$?
  kill "$watcher" 2>/dev/null || true
  wait "$watcher" 2>/dev/null || true
  # CI shows only the end of a log: repeat what failed there.
  if [ "$status" -ne 0 ]; then
    echo "== what failed"
    grep -E "✘|error:|Fatal error" "$log" | cut -c1-400 | sort -u | tail -60 || true
  fi
  if [ -s "$log.stuck" ]; then
    cat "$log.stuck"
    status=1
  fi
  rm -f "$log" "$log.stuck"
  return "$status"
}

build_app() {
  scripts/build-app.sh
  # The virtual machine that draws the screens gets a copy of this whole folder.
  if [ -n "${CI:-}" ]; then rm -rf .build; fi
}

# There is one screen per mockup, except Identity (the icon and the colours). A picture is
# good when it has the mockup's shape and is not a flat colour: real ones take 0.1 bytes or
# more per pixel, a flat one 0.02.
check_screens() {
  local folder="$1" mockup name file width height bytes bad=0 count=0
  for mockup in design/mockups/screens/*.png; do
    name="$(basename "$mockup")"
    [ "$name" = Identity.png ] && continue
    file="$folder/$name"
    count=$((count + 1))
    if [ ! -s "$file" ]; then
      echo "error: $name was not drawn"
      bad=1
      continue
    fi
    width="$(sips -g pixelWidth "$file" | awk '/pixelWidth/ {print $2}')"
    height="$(sips -g pixelHeight "$file" | awk '/pixelHeight/ {print $2}')"
    bytes="$(stat -f %z "$file")"
    echo "$name ${width}x${height} $bytes bytes"
    case "$name:${width}x${height}" in
      MenuBar.png:440x658 | MenuBar.png:880x1316) ;;
      Settings.png:780x664 | Settings.png:1560x1328) ;;
      Update*.png:780x664 | Update*.png:1560x1328) ;;
      MenuBar.png:* | Settings.png:* | Update*.png:*) echo "error: $name has the wrong size"; bad=1 ;;
      *:1280x820 | *:2560x1640) ;;
      *) echo "error: $name has the wrong size"; bad=1 ;;
    esac
    if [ $((bytes * 20)) -lt $((width * height)) ]; then
      echo "error: $name looks empty"
      bad=1
    fi
  done
  echo "== $count screens checked"
  return "$bad"
}

draw_screens() {
  local folder status=0
  folder="$(mktemp -d -t sauber-screens)"
  dist/Sauber.app/Contents/MacOS/Sauber --snapshot "$folder" >/dev/null || status=$?
  if [ "$status" -eq 0 ]; then
    check_screens "$folder" || status=$?
  else
    echo "error: the app could not draw the screens (exit $status)"
  fi
  rm -rf "$folder"
  return "$status"
}

case "${1:-}" in
  test) run_tests ;;
  app) build_app ;;
  screens) draw_screens ;;
  *) sed -n '2,8s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
esac
