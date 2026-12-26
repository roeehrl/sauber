#!/usr/bin/env bash
# Create Sauber's release key pair. Run it once, on the maintainer's Mac.
#
#   scripts/make-release-key.sh
#
# The key is ECDSA P-256. Its private half signs checksums.txt of every release
# (scripts/release.sh); its public half is built into every release build, and an
# installed copy installs an update only when that signature verifies. The private half
# never leaves this Mac and is never put in the repository.
#
# It writes three files into ~/.sauber-release (or SAUBER_RELEASE_DIR):
#   sauber-release.pem       the private key. Back it up; keep it secret.
#   sauber-release.pub       the public key as PEM. Commit it as packaging/release-key.pub.
#   sauber-release.pub.b64   the public key as one line of base64: the form the build
#                            embeds (RELEASE_PUBLIC_KEY_FILE of scripts/build-app.sh).
#
# It never overwrites a key: a second key would cut off every installed copy from updates.
set -euo pipefail

DIR="${SAUBER_RELEASE_DIR:-$HOME/.sauber-release}"
KEY="$DIR/sauber-release.pem"
PUB="$DIR/sauber-release.pub"
B64="$DIR/sauber-release.pub.b64"

die() { printf 'make-release-key: %s\n' "$*" >&2; exit 1; }

command -v openssl >/dev/null || die "openssl is required"

for f in "$KEY" "$PUB" "$B64"; do
  if [ -e "$f" ]; then
    die "$f already exists; not overwriting it. Installed copies of Sauber only accept updates signed with the key they were built with."
  fi
done

# Only the owner may read anything created from here on.
umask 077
mkdir -p "$DIR"
chmod 700 "$DIR"

# Work in a folder of its own and move the files into place at the end, so a failure
# half-way never leaves a private key without its public half.
TMP="$(mktemp -d "$DIR/.new.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

openssl ecparam -name prime256v1 -genkey -noout -out "$TMP/key.pem"
openssl ec -in "$TMP/key.pem" -pubout -out "$TMP/key.pub" 2>/dev/null
openssl ec -in "$TMP/key.pem" -pubout -outform DER 2>/dev/null | base64 | tr -d '\n' > "$TMP/key.pub.b64"
printf '\n' >> "$TMP/key.pub.b64"

# Prove the pair works the way a release uses it: sign with the private half exactly as
# scripts/release.sh does, verify with the public half.
printf 'sauber release key self-check\n' > "$TMP/message"
openssl dgst -sha256 -sign "$TMP/key.pem" -out "$TMP/message.sig" "$TMP/message"
openssl dgst -sha256 -verify "$TMP/key.pub" -signature "$TMP/message.sig" "$TMP/message" >/dev/null \
  || die "the new key does not verify its own signature; nothing was written"
[ "$(wc -c < "$TMP/key.pub.b64" | tr -d ' ')" -gt 100 ] || die "the public key came out empty; nothing was written"

chmod 600 "$TMP/key.pem"
chmod 644 "$TMP/key.pub" "$TMP/key.pub.b64"
# -n: never replace a file that appeared in the meantime.
mv -n "$TMP/key.pem" "$KEY"
mv -n "$TMP/key.pub" "$PUB"
mv -n "$TMP/key.pub.b64" "$B64"
[ -s "$KEY" ] && [ -s "$PUB" ] && [ -s "$B64" ] || die "the key files could not be put in $DIR"

cat <<TEXT
Created Sauber's release key in $DIR

Public key, in the form the build embeds:

$(cat "$B64")

Next:
  1. Back up the private key, $KEY, somewhere that is not this Mac (a password manager's
     secure note, an encrypted disk). If it is lost, installed copies can no longer
     verify new releases and need a manual reinstall. If it leaks, replace it: it cannot
     push an update by itself (the Apple developer signature and notarization must pass
     too), but it is one of the four checks.
  2. Commit the public key, so every release can be checked against it:
       cp "$PUB" packaging/release-key.pub
  3. Release builds embed it through scripts/release.sh. To embed it in a build of your
     own:  RELEASE_PUBLIC_KEY_FILE="$B64" scripts/build-app.sh
TEXT
