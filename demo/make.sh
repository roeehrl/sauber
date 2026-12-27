#!/bin/bash
# Makes every picture and film of Sauber from its own sample data: the ones in the README, the
# cards that links show, and the ones for the site. The app draws itself off screen, so
# nothing of this Mac gets into them but the icons of the well-known apps in the sample. One that
# is not installed gets a lettered tile.
#
#   demo/make.sh [stills|cards|films|voice|all]
#
# Everything lands in demo/out/, which Git ignores. `demo/make.sh install` then copies what
# the README shows to docs/assets/. The sound of the narrated film is not in the repository: put
# voice.mp3, agents.mp3, mcp.mp3 and music.mp3 in demo/out/sound/. Needs ffmpeg and cwebp (brew
# install ffmpeg webp).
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
  for name in overview-dark overview-light why large-files disk-map applications startup developer agent; do
    cp "$OUT/readme/$name.png" "docs/assets/$name.png"
  done
  cp "$OUT/films/hero-dark.gif" "$OUT/films/hero-light.gif" "$OUT/cards/social-card.png" docs/assets/
  exit
fi
case "$WHAT" in stills|cards|films|voice|all) ;; *) sed -n '2,14p' "$0"; exit 2 ;; esac

# English, whatever this Mac is set to.
export SAUBER_LANGUAGE=en

mkdir -p "$OUT"
swiftc -O demo/Compose.swift -o "$COMPOSE"
if [ -n "${APP:-}" ]; then
  SAUBER="$APP/Contents/MacOS/Sauber"
else
  swift build -c release --product SauberApp
  SAUBER="$(swift build -c release --show-bin-path)/SauberApp"
  # A bare program has no texts beside it and would show the keys where English differs from them.
  rm -rf "$(dirname "$SAUBER")/en.lproj"
  cp -R Localization/compiled/en.lproj "$(dirname "$SAUBER")/"
fi

if want stills || want cards; then
  "$SAUBER" --snapshot "$OUT/screens" Main Light Done Why LargeFiles DiskMap Applications Startup Duplicates Developer AgentAtWork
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
agent AgentAtWork dark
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

# narrate <silent film> <folder with the sound> <file>: every line of the voice starts with its
# scene, and the music steps back while it speaks. The music is shorter than the film: twice, at
# 28.54 s and at 39.84 s, it goes back a few whole bars, to a place where it plays the same, so that
# it still ends with the film.
narrate() {
  local graph="" names="" n=0 input from to at
  # Which recording, where the line begins and ends in it, and when it starts in the film.
  while read -r input from to at; do
    graph+="[$input:a]atrim=$from:$to,asetpts=PTS-STARTPTS,afade=t=in:d=0.03,adelay=$at:all=1[l$n];"
    names+="[l$n]"
    n=$((n + 1))
  done <<'LIST'
1 0.00 4.60 500
1 5.20 10.50 5250
1 10.85 15.15 10300
1 15.45 20.25 15600
1 20.50 24.45 22300
1 24.70 27.50 27300
3 0.00 5.20 31300
3 5.98 13.40 36700
3 14.20 20.08 44400
4 0.00 8.88 50950
1 27.75 30.40 60800
LIST
  graph+="${names}amix=inputs=$n:normalize=0,aresample=48000,aformat=channel_layouts=stereo,volume=10dB,alimiter=limit=0.8:level=0,apad=whole_dur=65.2,asplit[voice][key];"
  graph+="[2:a]aresample=48000,aformat=channel_layouts=stereo,asplit=3[a][b][c];[a]atrim=0:31.04[start];"
  graph+="[b]atrim=11.60:25.40,asetpts=PTS-STARTPTS[middle];[c]atrim=start=11.60,asetpts=PTS-STARTPTS[end];"
  graph+="[start][middle]acrossfade=d=2.5:c1=qsin:c2=qsin[most];[most][end]acrossfade=d=2.5:c1=qsin:c2=qsin,"
  graph+="volume=-8dB,afade=t=in:d=0.8,afade=t=out:st=62.7:d=2.5[bed];"
  graph+="[bed][key]sidechaincompress=threshold=0.02:ratio=5:attack=60:release=600[under];"
  graph+="[voice][under]amix=inputs=2:normalize=0,alimiter=limit=0.84:level=0[sound]"
  ffmpeg -loglevel error -y -i "$1" -i "$2/voice.mp3" -i "$2/music.mp3" -i "$2/agents.mp3" -i "$2/mcp.mp3" -filter_complex "$graph" \
    -map 0:v -map "[sound]" -map_metadata -1 -c:v copy -c:a aac -b:a 192k -t 65.2 -movflags +faststart "$3"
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
  film hero-wide dark "$OUT/films/hero-wide.mp4"
  film story dark "$OUT/films/story.mp4"
fi

if want voice; then
  film story-voice dark "$OUT/films/story-voice-silent.mp4"
  if [ -f "$OUT/sound/voice.mp3" ] && [ -f "$OUT/sound/agents.mp3" ] && [ -f "$OUT/sound/mcp.mp3" ] && [ -f "$OUT/sound/music.mp3" ]; then
    narrate "$OUT/films/story-voice-silent.mp4" "$OUT/sound" "$OUT/films/story-voice.mp4"
  else
    echo "No voice.mp3, agents.mp3, mcp.mp3 and music.mp3 in $OUT/sound: story-voice stays silent."
  fi
fi

find "$OUT" -name '*.png' -path '*/readme/*' -o -name '*.gif' -o -name '*.mp4' -o -path '*/cards/*.png' | xargs ls -la | awk '{print $5, $NF}'
