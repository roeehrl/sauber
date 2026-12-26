#!/bin/bash
# Makes every picture and film of Sauber from its own sample data: the ones in the README, the
# cards that links show, and the ones for the site. The app draws itself off screen, so
# nothing of this Mac gets into them, and the same code gives the same pictures.
#
#   demo/make.sh [stills|cards|films|voice|all]
#
# Everything lands in demo/out/, which Git ignores. `demo/make.sh install` then copies what
# the README shows to docs/assets/. Needs ffmpeg and cwebp (brew install ffmpeg webp).
#
#   APP=/Applications/Sauber.app demo/make.sh    take the pictures of this build instead
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=demo/out
ICON=docs/assets/icon.png
COMPOSE="$OUT/compose"
WHAT="${1:-all}"

want() { [ "$WHAT" = all ] || [ "$WHAT" = "$1" ]; }

if [ "$WHAT" = install ]; then
  for name in overview-dark overview-light why large-files disk-map applications startup developer; do
    cp "$OUT/readme/$name.png" "docs/assets/$name.png"
  done
  cp "$OUT/films/hero-dark.gif" "$OUT/films/hero-light.gif" "$OUT/cards/social-card.png" docs/assets/
  exit
fi
case "$WHAT" in stills|cards|films|voice|all) ;; *) sed -n '2,13p' "$0"; exit 2 ;; esac

mkdir -p "$OUT"
swiftc -O demo/Compose.swift -o "$COMPOSE"
if [ -n "${APP:-}" ]; then
  SAUBER="$APP/Contents/MacOS/Sauber"
else
  swift build -c release --product SauberApp
  SAUBER="$(swift build -c release --show-bin-path)/SauberApp"
fi

if want stills || want cards; then
  "$SAUBER" --snapshot "$OUT/screens" Main Light Done Why LargeFiles DiskMap Applications Startup Duplicates Developer
fi

if want stills; then
  mkdir -p "$OUT/readme" "$OUT/site"
  # Name of the picture, name of the screen, dark or light.
  while read -r name screen look; do
    "$COMPOSE" still "$OUT/screens/$screen.png" "$OUT/readme/$name.png" 1600 "$look"
    "$COMPOSE" still "$OUT/screens/$screen.png" "$OUT/site/$name.png" 2752 "$look"
  done <<'LIST'
overview-dark Main dark
overview-light Light light
why Why dark
cleaned Done dark
large-files LargeFiles dark
disk-map DiskMap dark
applications Applications dark
startup Startup dark
duplicates Duplicates dark
developer Developer dark
LIST
  # For phones, where the words in a whole window cannot be read.
  "$COMPOSE" crop "$OUT/screens/Main.png" "$OUT/site/overview-close.png" 256 52 1008 470 2016
  "$COMPOSE" crop "$OUT/screens/Why.png" "$OUT/site/why-close.png" 972 110 278 396 1112
  for file in "$OUT"/site/*.png; do cwebp -quiet -q 86 -alpha_q 95 "$file" -o "${file%.png}.webp"; done
fi

if want cards; then
  mkdir -p "$OUT/cards"
  "$COMPOSE" card "$OUT/screens/Main.png" "$ICON" "$OUT/cards/social-card.png" 1280 640
  "$COMPOSE" card "$OUT/screens/Main.png" "$ICON" "$OUT/cards/link-card.png" 1200 630
fi

# film <name> <dark|light> <file>: the frames of a film, cut together.
film() {
  local size
  size="$("$COMPOSE" film "$1" "$OUT/frames/$2" "$ICON" "$2" size)"
  "$COMPOSE" film "$1" "$OUT/frames/$2" "$ICON" "$2" | ffmpeg -loglevel error -y \
    -f rawvideo -pix_fmt bgra -s "$size" -r 30 -i - -map_metadata -1 \
    -vf "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p" \
    -colorspace bt709 -color_primaries bt709 -color_trc bt709 \
    -c:v libx264 -crf 20 -preset slow -movflags +faststart "$3"
}

if want films || want voice; then
  mkdir -p "$OUT/films"
  for look in dark light; do
    if want films || [ "$look" = dark ]; then
      rm -rf "$OUT/frames/$look"
      # shellcheck disable=SC2046
      "$SAUBER" --film "$OUT/frames/$look" $([ "$look" = light ] && echo light)
    fi
  done
fi

if want films; then
  for look in dark light; do
    film hero "$look" "$OUT/films/hero-$look.mp4"
    # From the frames themselves: what the MP4 loses would make the GIF bigger.
    "$COMPOSE" film hero "$OUT/frames/$look" "$ICON" "$look" | ffmpeg -loglevel error -y \
      -f rawvideo -pix_fmt bgra -s "$("$COMPOSE" film hero "$OUT/frames/$look" "$ICON" "$look" size)" -r 30 -i - -vf \
      "fps=10,scale=880:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=64:stats_mode=full[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
      "$OUT/films/hero-$look.gif"
  done
  film story dark "$OUT/films/story.mp4"
fi

if want voice; then
  film story-voice dark "$OUT/films/story-voice-silent.mp4"
fi

find "$OUT" -name '*.png' -path '*/readme/*' -o -name '*.gif' -o -name '*.mp4' -o -path '*/cards/*.png' | xargs ls -la | awk '{print $5, $NF}'
