#!/bin/sh
# Assemble the downloaded per-leg .apk files into a signed apk repository
# laid out the way apk expects, then leave it in ./public for Pages.
#
# Layout, and it matters -- apk appends /<arch>/APKINDEX.tar.gz to whatever
# is in /etc/apk/repositories, so the branch and repo name are part of the
# path and only the arch is implicit:
#
#   public/v3.24/main/x86_64/APKINDEX.tar.gz
#   public/v3.24/main/aarch64/APKINDEX.tar.gz
#   public/v3.23/main/...
#
# giving a repositories line of
#   https://gounthar.github.io/xen-guest-agent-apk/v3.24/main
#
# Expects artifacts/<alpine>-<arch>/**/*.apk from actions/download-artifact.
set -eu

: "${ABUILD_PRIVKEY:?ABUILD_PRIVKEY is required}"
: "${ABUILD_KEYNAME:?ABUILD_KEYNAME is required}"

mkdir -p ~/.abuild
printf '%s\n' "$ABUILD_PRIVKEY" >"$HOME/.abuild/$ABUILD_KEYNAME"
chmod 600 "$HOME/.abuild/$ABUILD_KEYNAME"
echo "PACKAGER_PRIVKEY=$HOME/.abuild/$ABUILD_KEYNAME" >"$HOME/.abuild/abuild.conf"

# abuild-sign derives the public key name from the private one and expects it
# alongside. Same trap as in build-in-alpine.sh.
openssl rsa -in "$HOME/.abuild/$ABUILD_KEYNAME" -pubout \
  -out "$HOME/.abuild/${ABUILD_KEYNAME}.pub" 2>/dev/null

# `apk index` verifies every package it is asked to index and refuses the lot
# with "UNTRUSTED signature" if the key that signed them is not in
# /etc/apk/keys. These packages were signed by exactly this key one job ago.
mkdir -p /etc/apk/keys
cp "$HOME/.abuild/${ABUILD_KEYNAME}.pub" /etc/apk/keys/

rm -rf public
mkdir -p public

# Publish the public key at the site root. Consumers drop this into
# /etc/apk/keys/ and only then does `apk add` work without --allow-untrusted.
cp "$HOME/.abuild/${ABUILD_KEYNAME}.pub" "public/${ABUILD_KEYNAME}.pub"

found_any=0
for leg in artifacts/*/; do
  [ -d "$leg" ] || continue
  name="$(basename "$leg")" # e.g. 3.24-x86_64
  alpine="${name%%-*}"
  arch="${name#*-}"
  dest="public/v${alpine}/main/${arch}"
  mkdir -p "$dest"

  # abuild writes into <REPODEST>/<repo>/<arch>/, so the .apk files sit at an
  # unpredictable depth. Find them rather than assuming.
  find "$leg" -name '*.apk' -exec cp {} "$dest/" \;
  count="$(find "$dest" -name '*.apk' | wc -l)"

  if [ "$count" -eq 0 ]; then
    echo "error: no .apk found for $name - the build leg produced nothing" >&2
    exit 1
  fi

  echo "### indexing $dest ($count packages)"
  (
    cd "$dest"
    apk index --rewrite-arch "$arch" -o APKINDEX.unsigned.tar.gz ./*.apk
    abuild-sign -k "$HOME/.abuild/$ABUILD_KEYNAME" APKINDEX.unsigned.tar.gz
    mv APKINDEX.unsigned.tar.gz APKINDEX.tar.gz
  )
  found_any=1
done

if [ "$found_any" -eq 0 ]; then
  echo "error: no build artifacts were downloaded - nothing to publish" >&2
  exit 1
fi

echo "### published tree:"
find public -type f | sort
