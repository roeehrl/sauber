#!/usr/bin/env bash
# Build Sauber.app into dist/.
#
#   scripts/build-app.sh
#
# Environment:
#   VERSION                  the version to stamp into the app; default: the newest git tag
#                            without its "v", or 0.0.0-dev when there is none
#   CONFIG                   release (default) or debug
#   ARCHS                    the chip types to build for; default for release: "arm64 x86_64",
#                            one app for Apple silicon and Intel Macs. Default for debug: this Mac's.
#   EDITION                  direct (default), or appstore: the edition for the Mac App Store,
#                            in dist/AppStore/Sauber.app. It is sandboxed and has no helper
#                            tool, no command and no updater (App Review Guidelines, 2.4.5).
#   SIGN_IDENTITY            a codesign identity; default "-" (ad hoc). An ad hoc build runs,
#                            but macOS forgets its permissions on every rebuild and it cannot
#                            have a helper tool.
#   RELEASE_PUBLIC_KEY_FILE  the release key in base64 (one line). A build without it can
#                            check for updates but never installs one.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
VERSION="${VERSION:-$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-0.0.0-dev}"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
BUNDLE_ID="io.github.roeehrl.sauber"
HELPER_LABEL="io.github.roeehrl.sauber.helper"
EDITION="${EDITION:-direct}"
case "$EDITION" in
  direct) APP="dist/Sauber.app" ;;
  appstore) APP="dist/AppStore/Sauber.app" ;;
  *) echo "build-app: EDITION is direct or appstore, not $EDITION" >&2; exit 1 ;;
esac

say() { printf '==> %s\n' "$*"; }

if [ -z "${ARCHS+x}" ]; then
  if [ "$CONFIG" = release ]; then ARCHS="arm64 x86_64"; else ARCHS=""; fi
fi
ARCH_FLAGS=()
for a in $ARCHS; do ARCH_FLAGS+=(--arch "$a"); done

say "Building $VERSION ($CONFIG${ARCHS:+, $ARCHS})"
swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"
# Every program in the app must hold every chip type that was asked for: an app with one
# half missing opens on one kind of Mac and is refused on the other.
for program in SauberApp SauberHelper sauber; do
  for a in $ARCHS; do
    lipo -archs "$BIN/$program" | tr ' ' '\n' | grep -qx "$a" \
      || { echo "build-app: $program was not built for $a" >&2; exit 1; }
  done
done

say "Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/SauberApp" "$APP/Contents/MacOS/Sauber"
cp packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The translations: one folder per language, compiled by scripts/strings.sh.
LANGUAGES=""
for lproj in Localization/compiled/*.lproj; do
  [ -d "$lproj" ] || continue
  cp -R "$lproj" "$APP/Contents/Resources/"
  LANGUAGES="$LANGUAGES		<string>$(basename "$lproj" .lproj)</string>
"
done
EDITION_KEYS=""
if [ "$EDITION" = appstore ]; then
  # One program and nothing beside it: no root helper, no command, no launch daemon.
  EDITION_KEYS="	<key>SauberEdition</key>
	<string>appStore</string>
	<key>ITSAppUsesNonExemptEncryption</key>
	<false/>"
else
  mkdir -p "$APP/Contents/Resources/bin" "$APP/Contents/Library/LaunchDaemons"
  cp "$BIN/SauberHelper" "$APP/Contents/MacOS/SauberHelper"
  cp "$BIN/sauber" "$APP/Contents/Resources/bin/sauber"
  if [ -f "packaging/$HELPER_LABEL.plist" ]; then
    cp "packaging/$HELPER_LABEL.plist" "$APP/Contents/Library/LaunchDaemons/$HELPER_LABEL.plist"
  fi
fi

RELEASE_KEY=""
if [ -n "${RELEASE_PUBLIC_KEY_FILE:-}" ]; then
  [ -r "$RELEASE_PUBLIC_KEY_FILE" ] || { echo "build-app: cannot read $RELEASE_PUBLIC_KEY_FILE" >&2; exit 1; }
  RELEASE_KEY="$(tr -d '\n\r ' < "$RELEASE_PUBLIC_KEY_FILE")"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleLocalizations</key>
	<array>
$LANGUAGES	</array>
	<key>CFBundleExecutable</key>
	<string>Sauber</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>$BUNDLE_ID</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Sauber</string>
	<key>CFBundleDisplayName</key>
	<string>Sauber</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$BUILD_NUMBER</string>
	<key>LSRequiresNativeExecution</key>
	<true/>
	<key>CFBundleURLTypes</key>
	<array>
		<dict>
			<key>CFBundleURLName</key>
			<string>$BUNDLE_ID</string>
			<key>CFBundleURLSchemes</key>
			<array>
				<string>sauber</string>
			</array>
		</dict>
	</array>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.utilities</string>
	<key>LSMinimumSystemVersion</key>
	<string>15.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
	<key>NSSupportsAutomaticTermination</key>
	<false/>
	<key>SauberReleasePublicKey</key>
	<string>$RELEASE_KEY</string>
$EDITION_KEYS
</dict>
</plist>
EOF
plutil -lint "$APP/Contents/Info.plist" >/dev/null

say "Signing with ${SIGN_IDENTITY/#-/ad hoc identity}"
SIGN_FLAGS=(--force --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" != "-" ]; then
  SIGN_FLAGS+=(--options runtime --timestamp)
fi
# Inside out: the command and the helper first, the app around them last.
if [ "$EDITION" = appstore ]; then
  codesign "${SIGN_FLAGS[@]}" --entitlements packaging/AppStore.entitlements "$APP"
  codesign -d --entitlements - "$APP" 2>/dev/null | grep -q "com.apple.security.app-sandbox" ||
    { echo "build-app: the App Store edition is not sandboxed" >&2; exit 1; }
else
  codesign "${SIGN_FLAGS[@]}" --identifier "$BUNDLE_ID.cli" "$APP/Contents/Resources/bin/sauber"
  codesign "${SIGN_FLAGS[@]}" --identifier "$HELPER_LABEL" "$APP/Contents/MacOS/SauberHelper"
  codesign "${SIGN_FLAGS[@]}" "$APP"
fi
codesign --verify --deep --strict "$APP"

say "Built $APP ($(du -sh "$APP" | cut -f1))"
