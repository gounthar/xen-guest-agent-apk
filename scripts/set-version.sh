#!/bin/sh
# Stamp a snapshot commit and version into the APKBUILD.
#
# Usage: scripts/set-version.sh <full-commit-sha> [YYYYMMDD]
#
# Version scheme is aports' snapshot convention: <upstream-version>_git<date>.
# The ordering that buys us is the whole point of the scheme:
#
#   0.5.0_git20260813  <  0.5.0_git20260901  <  0.5.0
#
# so the day Yann Dirson tags a real 0.5.0, `apk upgrade` moves every guest
# off our snapshot and onto the real release with nobody intervening. That is
# what makes this a stopgap rather than a fork.
set -eu

sha="${1:?usage: set-version.sh <sha> [date]}"
date_stamp="${2:-$(date -u +%Y%m%d)}"

case "$sha" in
[0-9a-f]*) : ;;
*)
  echo "error: '$sha' does not look like a commit sha" >&2
  exit 1
  ;;
esac

# Read the upstream crate version rather than hardcoding 0.5.0: when upstream
# finally bumps Cargo.toml, the snapshot version should follow it on its own.
upstream_version="$(
  curl -fsSL "https://gitlab.com/xen-project/xen-guest-agent/-/raw/$sha/Cargo.toml" |
    awk -F'"' '/^version = /{print $2; exit}'
)"

if [ -z "$upstream_version" ]; then
  echo "error: could not read version from Cargo.toml at $sha" >&2
  exit 1
fi

# Alpine's pkgver cannot contain a hyphen, so "0.5.0-dev" becomes "0.5.0".
# The _git<date> suffix already says it is a pre-release snapshot.
base="${upstream_version%%-*}"
pkgver="${base}_git${date_stamp}"

sed -i \
  -e "s/^pkgver=.*/pkgver=$pkgver/" \
  -e "s/^_commit=.*/_commit=$sha/" \
  APKBUILD

echo "APKBUILD stamped: pkgver=$pkgver _commit=$sha"
echo "  (upstream Cargo.toml says $upstream_version)"
