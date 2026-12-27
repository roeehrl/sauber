#!/usr/bin/env bash
# Make a Sauber release on the maintainer's Mac. No signing key or Apple credential ever
# leaves this machine.
#
#   scripts/release.sh v1.5.0
#
# 1. checks the tag, that the working tree is clean and is the tagged commit, the Developer
#    ID identity, the release key and the notary profile;
# 2. builds Sauber.app from the tag with scripts/build-app.sh, signed with the Developer ID
#    identity (hardened runtime), with the release key's public half built in;
# 3. notarizes the app with notarytool and staples the ticket to it;
# 4. makes Sauber-<version>.dmg with a window that shows what to do (dmgbuild), signs, notarizes and staples it too;
# 5. writes checksums.txt, signs it with the release key (checksums.txt.sig);
# 6. uploads them to a draft GitHub release, with the disk image a second time as Sauber.dmg. Publishing stays a separate,
#    manual step.
#
# An installed copy updates only to a release that passes four checks: this signature, the
# checksum, the same Apple developer team, and Gatekeeper. Steps 2 to 5 make each of them
# pass; the script proves that before it uploads anything.
#
# Environment:
#   TEAM                     default: J9WSQUD2PU (Codonic Dev LLC), the team Sauber's releases
#                            are signed by. An installed copy refuses a release of another
#                            team, so the script does too.
#   SIGN_IDENTITY            default: the "Developer ID Application" identity of TEAM
#   NOTARY_PROFILE           default: sauber-notary
#                            (xcrun notarytool store-credentials sauber-notary ...)
#   SAUBER_RELEASE_KEY_FILE  default: ~/.sauber-release/sauber-release.pem
#                            (scripts/make-release-key.sh)
#   NOTES_FILE               the release notes, as a short list ("- ..." lines). The app
#                            shows them under "What's new". Without it the draft gets
#                            GitHub's generated notes, to be edited before publishing.
#   DMGBUILD                 default: dmgbuild on the PATH, else ~/tools/dmgbuild-venv
#   DRY_RUN=1                build, sign and check everything, but skip notarization and
#                            upload nothing
set -euo pipefail

REPO="roeehrl/sauber"
TAG="${1:?usage: scripts/release.sh vX.Y.Z}"
VERSION="${TAG#v}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KEY="${SAUBER_RELEASE_KEY_FILE:-$HOME/.sauber-release/sauber-release.pem}"
TEAM="${TEAM:-J9WSQUD2PU}"
NOTARY_PROFILE="${NOTARY_PROFILE:-sauber-notary}"
NOTES_FILE="${NOTES_FILE:-}"
DRY_RUN="${DRY_RUN:-}"
DMGBUILD="${DMGBUILD:-$(command -v dmgbuild || echo "$HOME/tools/dmgbuild-venv/bin/dmgbuild")}"
BUNDLE_ID="io.github.roeehrl.sauber"
APP="$ROOT/dist/Sauber.app"
DMG_NAME="Sauber-$VERSION.dmg"

say() { printf '\n==> %s\n' "$*"; }
die() { printf 'release: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- before anything is built

[ "$(uname -s)" = Darwin ] || die "run this on the maintainer's Mac"
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || die "$TAG is not a version tag like v1.5.0"
for c in git swift swiftc openssl xcrun codesign security shasum ditto hdiutil spctl plutil lipo; do
  command -v "$c" >/dev/null || die "$c is required"
done
[ -x "$DMGBUILD" ] || die "dmgbuild is required: python3 -m venv ~/tools/dmgbuild-venv && ~/tools/dmgbuild-venv/bin/pip install dmgbuild"
[ -n "$DRY_RUN" ] || command -v gh >/dev/null || die "gh (the GitHub command-line tool) is required to upload"
[ -x "$ROOT/scripts/build-app.sh" ] || die "scripts/build-app.sh is missing"
[ -r "$KEY" ] || die "release key not found at $KEY; create it once with scripts/make-release-key.sh"
[ -z "$NOTES_FILE" ] || [ -r "$NOTES_FILE" ] || die "cannot read NOTES_FILE $NOTES_FILE"
# The script works from the repository's root: keep relative paths pointing where they did.
case "$KEY" in /*) ;; *) KEY="$PWD/$KEY" ;; esac
case "$NOTES_FILE" in "" | /*) ;; *) NOTES_FILE="$PWD/$NOTES_FILE" ;; esac

say "Checking the tag and the working tree"
cd "$ROOT"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || die "tag $TAG not found; tag the commit first"
[ -z "$(git status --porcelain)" ] || die "the working tree has changes; commit or stash them, so the release is exactly what is tagged"
[ "$(git rev-parse HEAD)" = "$(git rev-parse "$TAG^{commit}")" ] \
  || die "HEAD is not the commit tagged $TAG; check out the tag first"

# The release key must be the one whose public half the tagged source carries. Signing
# with any other key would make a release that no installed copy accepts.
[ -r packaging/release-key.pub ] \
  || die "packaging/release-key.pub is missing at $TAG; commit the public key that scripts/make-release-key.sh wrote"
openssl ec -in "$KEY" -pubout 2>/dev/null | diff -q - packaging/release-key.pub >/dev/null \
  || die "$KEY does not match packaging/release-key.pub at $TAG"

say "Checking the signing identity"
SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
  | awk -F'"' -v t="($TEAM)" '/Developer ID Application/ && index($2, t) { print $2; exit }')}"
[ -n "$SIGN_IDENTITY" ] || die "no Developer ID Application identity of team $TEAM in the keychain"
case "$SIGN_IDENTITY" in
  "Developer ID Application: "*"($TEAM)") ;;
  *) die "\"$SIGN_IDENTITY\" is not a Developer ID Application identity of team $TEAM: installed copies would refuse this release" ;;
esac
echo "$SIGN_IDENTITY"

if [ -z "$DRY_RUN" ]; then
  say "Checking the notary profile and the draft release"
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
    || die "notary profile '$NOTARY_PROFILE' does not work; create it with: xcrun notarytool store-credentials $NOTARY_PROFILE --key <AuthKey.p8> --key-id <id> --issuer <issuer-id>"
  # An existing release for the tag must still be a draft: a published one is never changed.
  if draft="$(gh release view "$TAG" -R "$REPO" --json isDraft --jq .isDraft 2>/dev/null)"; then
    [ "$draft" = true ] || die "$TAG is already published; refusing to change it"
  fi
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sauber-release.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/out"
mkdir -p "$OUT"

# signed_by_team fails unless a signed program or app is of TEAM, with the hardened runtime.
signed_by_team() {
  local info
  info="$(codesign -dv --verbose=2 "$1" 2>&1)"
  grep -qx "TeamIdentifier=$TEAM" <<< "$info" || die "$(basename "$1") is not signed by team $TEAM"
  grep -q 'flags=.*runtime' <<< "$info" || die "$(basename "$1") is not signed with the hardened runtime"
}

# notarize sends a zip or a disk image to Apple and waits for the verdict.
notarize() {
  if [ -n "$DRY_RUN" ]; then
    echo "(dry run: not notarizing $(basename "$1"))"
    return
  fi
  local status
  status="$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json \
    | sed -n 's/.*"status" *: *"\([^"]*\)".*/\1/p')"
  [ "$status" = Accepted ] || die "notarization of $(basename "$1") ended with status '$status'"
}

# ---------------------------------------------------------------- the app

say "Building Sauber $VERSION"
# The public half of the release key, in the form the build embeds: one line of base64.
PUBKEY="$(openssl ec -in "$KEY" -pubout -outform DER 2>/dev/null | base64 | tr -d '\n')"
[ -n "$PUBKEY" ] || die "cannot read the public key from $KEY"
printf '%s\n' "$PUBKEY" > "$WORK/release-key.b64"
env VERSION="$VERSION" CONFIG=release SIGN_IDENTITY="$SIGN_IDENTITY" RELEASE_PUBLIC_KEY_FILE="$WORK/release-key.b64" \
  scripts/build-app.sh
[ -d "$APP" ] || die "scripts/build-app.sh did not produce $APP"

say "Checking what was built"
plist="$APP/Contents/Info.plist"
[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$VERSION" ] || die "the app is not version $VERSION"
[ "$(plutil -extract CFBundleIdentifier raw "$plist")" = "$BUNDLE_ID" ] || die "the app is not $BUNDLE_ID"
[ "$(plutil -extract SauberReleasePublicKey raw "$plist")" = "$PUBKEY" ] || die "the app does not carry the release key"
codesign --verify --deep --strict "$APP" || die "the app's signature does not verify"
signed_by_team "$APP"
# Everything executable inside the app: the helper and the command.
while IFS= read -r program; do
  signed_by_team "$program"
  # A release is one app for both kinds of Mac. With one half missing, the other kind
  # refuses to open it.
  for a in arm64 x86_64; do
    lipo -archs "$program" | tr ' ' '\n' | grep -qx "$a" || die "$(basename "$program") was not built for $a"
  done
done < <(find "$APP/Contents/MacOS" "$APP/Contents/Resources/bin" -type f -perm -u+x)
cli="$APP/Contents/Resources/bin/sauber"
[ -x "$cli" ] || die "the app has no sauber command"

say "Notarizing the app"
ditto -c -k --keepParent "$APP" "$WORK/Sauber.zip"
notarize "$WORK/Sauber.zip"
if [ -z "$DRY_RUN" ]; then
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute "$APP" || die "macOS does not accept the app"
fi

# ---------------------------------------------------------------- the disk image

say "Making $DMG_NAME"
DMG="$OUT/$DMG_NAME"
# dmgbuild lays out the window (packaging/dmg/settings.py) without opening Finder.
mkdir -p "$WORK/dmg"
swiftc -O packaging/dmg/DMGBackground.swift -o "$WORK/dmg/DMGBackground"
"$WORK/dmg/DMGBackground" "$WORK/dmg"
"$DMGBUILD" -s packaging/dmg/settings.py -D app="$APP" -D background="$WORK/dmg/background.png" Sauber "$DMG" >/dev/null
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
notarize "$DMG"
if [ -z "$DRY_RUN" ]; then
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
fi

say "Checking the app inside the disk image"
# What an installed copy will do with it: open the image, copy the app out, check it.
MNT="$WORK/mnt"
mkdir -p "$MNT"
if ! diskutil image attach --readOnly --nobrowse --mountPoint "$MNT" "$DMG" >/dev/null 2>&1; then
  hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$MNT" "$DMG"
fi
detach() { diskutil eject "$MNT" >/dev/null 2>&1 || hdiutil detach -quiet -force "$MNT" >/dev/null 2>&1 || true; }
trap 'detach; rm -rf "$WORK"' EXIT
[ -d "$MNT/Sauber.app" ] || die "the disk image has no Sauber.app"
ditto "$MNT/Sauber.app" "$WORK/check/Sauber.app"
detach
trap 'rm -rf "$WORK"' EXIT
codesign --verify --deep --strict "$WORK/check/Sauber.app" || die "the app in the disk image does not verify"
signed_by_team "$WORK/check/Sauber.app"
if [ -z "$DRY_RUN" ]; then
  spctl --assess --type execute "$WORK/check/Sauber.app" || die "macOS does not accept the app in the disk image"
fi

# ---------------------------------------------------------------- checksums and their signature

say "checksums.txt and its signature"
(cd "$OUT" && shasum -a 256 -- "$DMG_NAME" > "$WORK/checksums.txt")
mv "$WORK/checksums.txt" "$OUT/checksums.txt"
openssl dgst -sha256 -sign "$KEY" -out "$OUT/checksums.txt.sig" "$OUT/checksums.txt"
openssl dgst -sha256 -verify packaging/release-key.pub -signature "$OUT/checksums.txt.sig" "$OUT/checksums.txt"
cat "$OUT/checksums.txt"

if [ -n "$DRY_RUN" ]; then
  say "Dry run complete: nothing was notarized and nothing was uploaded"
  exit 0
fi

# ---------------------------------------------------------------- the draft release

say "Uploading to the draft release"
if ! gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
  create=(gh release create "$TAG" -R "$REPO" --draft --verify-tag --title "Sauber $VERSION")
  if [ -n "$NOTES_FILE" ]; then
    create+=(--notes-file "$NOTES_FILE")
  else
    create+=(--generate-notes)
  fi
  # A tag with a pre-release suffix (v1.5.0-rc.1) must be a pre-release, so that GitHub's
  # "latest release", which the app and `sauber update` read, never points to it.
  case "$TAG" in *-*) create+=(--prerelease) ;; esac
  "${create[@]}"
fi
# The same disk image once more under a name without the version, so that one link always
# gives the newest release: https://github.com/roeehrl/sauber/releases/latest/download/Sauber.dmg
# The app and `sauber update` go by the name with the version and the signed checksum of it.
cp "$DMG" "$OUT/Sauber.dmg"
gh release upload "$TAG" -R "$REPO" --clobber "$DMG" "$OUT/Sauber.dmg" "$OUT/checksums.txt" "$OUT/checksums.txt.sig"

say "Done. Review the draft, then publish it:"
echo "  https://github.com/$REPO/releases   (drafts are at the top)"
[ -n "$NOTES_FILE" ] || echo "  Edit the notes into a short list first: the app shows them under \"What's new\"."
case "$TAG" in
  *-*) echo "  gh release edit $TAG -R $REPO --draft=false --prerelease" ;;
  *) echo "  gh release edit $TAG -R $REPO --draft=false --latest" ;;
esac
echo "Then prove that the release before it updates itself:  scripts/update-check.sh <the tag before $TAG>"
