#!/usr/bin/env bash
# Prove, on a real Mac, that an older Sauber updates itself in place to the newest release:
# the download, the four checks and the swap of the app, which need the signed, notarized
# disk image and so cannot run in CI. Run it right after publishing a release (the update
# reads GitHub's latest release):
#
#   scripts/update-check.sh v1.4.2        # the release before the one just published
#
# It works in a temporary folder with a home folder of its own. /Applications, the
# installed Sauber, its settings and its log are not touched.
#
# Environment:
#   TEAM   default: J9WSQUD2PU (Codonic Dev LLC), the team releases are signed by
set -euo pipefail

REPO="roeehrl/sauber"
TEAM="${TEAM:-J9WSQUD2PU}"
from="${1:?usage: scripts/update-check.sh <older tag>}"

say() { printf '==> %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || fail "run this on a Mac"
for c in gh ditto codesign spctl plutil; do
  command -v "$c" >/dev/null || fail "$c is required"
done

work="$(mktemp -d "${TMPDIR:-/tmp}/sauber-update-check.XXXXXX")"
detach() { diskutil eject "$work/mnt" >/dev/null 2>&1 || hdiutil detach -quiet -force "$work/mnt" >/dev/null 2>&1 || true; }
trap 'detach; rm -rf "$work"' EXIT

latest="$(gh release view -R "$REPO" --json tagName -q .tagName)" || fail "cannot read the latest release of $REPO"
[ "$latest" != "$from" ] || fail "$from is the latest release; pass the one before it"

say "$from's app, in $work/Applications"
gh release download "$from" -R "$REPO" -p "Sauber-${from#v}.dmg" -D "$work"
mkdir -p "$work/mnt" "$work/Applications" "$work/home"
dmg="$work/Sauber-${from#v}.dmg"
# macOS 27 deprecates hdiutil attach for diskutil image attach.
if ! diskutil image attach --readOnly --nobrowse --mountPoint "$work/mnt" "$dmg" >/dev/null 2>&1; then
  hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$work/mnt" "$dmg"
fi
ditto "$work/mnt/Sauber.app" "$work/Applications/Sauber.app"
detach

app="$work/Applications/Sauber.app"
cli="$app/Contents/Resources/bin/sauber"
version_of() { plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist"; }
[ "$(version_of "$app")" = "${from#v}" ] || fail "the old app is not ${from#v}: $(version_of "$app")"
[ -x "$cli" ] || fail "the old app has no sauber command"

# The old app runs with a home folder of its own, so its state and log stay out of the real
# ones. Its Keychain is then not the real one either, so the token it needs for the private
# repository is handed over the way the GitHub tool reads it: in GH_TOKEN.
token="$(gh auth token --hostname github.com)" || fail "gh is not signed in; run: gh auth login"
old_sauber() {
  env HOME="$work/home" CFFIXED_USER_HOME="$work/home" GH_TOKEN="$token" "$cli" "$@"
}

say "sauber update --check, from the old app's own command"
old_sauber update --check | tee "$work/check.txt"
grep -q "Sauber ${latest#v} is available (you have ${from#v})" "$work/check.txt" \
  || fail "the old app does not see ${latest#v}"

say "sauber update --yes"
old_sauber update --yes

say "The app in its place is $latest, signed and accepted by macOS"
[ "$(version_of "$app")" = "${latest#v}" ] || fail "after the update the app is $(version_of "$app")"
codesign --verify --deep --strict "$app" || fail "the new app's signature does not verify"
signature="$(codesign -dv "$app" 2>&1)"
grep -qx "TeamIdentifier=$TEAM" <<< "$signature" || fail "the new app is not signed by the release team ($TEAM)"
spctl --assess --type execute "$app" || fail "macOS does not accept the new app"

# Nothing may be left beside the app: no work folder, no old copy.
while IFS= read -r left; do
  [ "$left" = "$app" ] || fail "the update left $left beside the app"
done < <(find "$work/Applications" -mindepth 1 -maxdepth 1)

# The update keeps its notes in the home folder it was given, and tidies up after itself.
state="$work/home/Library/Application Support/Sauber"
[ -f "$state/state/last-update.json" ] || fail "the update did not write down that it happened (or wrote outside $work/home)"
grep -q "\"to\" *: *\"${latest#v}\"" "$state/state/last-update.json" || fail "last-update.json does not name ${latest#v}"
if [ -d "$state/updates" ] && [ -n "$(ls -A "$state/updates")" ]; then
  fail "the update left files in $state/updates"
fi

say "And it now says it is the latest"
old_sauber update --check | tee "$work/check.txt"
grep -q "is the latest release (you have ${latest#v})" "$work/check.txt" || fail "the updated app still sees an update"

echo "OK: $from → $latest in place"
