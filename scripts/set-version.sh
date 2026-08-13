#!/bin/sh
# Stamp the ref being built into the APKBUILD.
#
# Usage: scripts/set-version.sh <kind> <ref> [YYYYMMDD]
#          kind = snapshot   ref = full commit sha of upstream main
#          kind = tag        ref = upstream tag name, e.g. 0.5.0
#
# Snapshots use aports' convention, <upstream-version>_git<date>. The ordering
# that buys us is the entire point:
#
#   0.5.0_git20260813  <  0.5.0_git20260901  <  0.5.0
#
# so the day upstream tags a real 0.5.0, `apk upgrade` moves every guest off
# our snapshots and onto the real release with nobody intervening. That is what
# makes this a stopgap rather than a fork. Tags therefore stamp the bare
# version, with no suffix at all.
set -eu

kind="${1:?usage: set-version.sh <snapshot|tag> <ref> [date]}"
ref="${2:?usage: set-version.sh <snapshot|tag> <ref> [date]}"
date_stamp="${3:-$(date -u +%Y%m%d)}"

case "$kind" in
tag)
  # Tolerate a leading v even though upstream does not use one today.
  pkgver="${ref#v}"
  # Belt and braces: resolve-upstream.sh already refuses non-numeric tags, but
  # this script is also run by hand. An invalid pkgver does not fail here, it
  # fails much later inside abuild with a message about the APKBUILD rather
  # than about the tag.
  if ! printf '%s' "$pkgver" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
    echo "error: '$ref' does not map to a valid Alpine pkgver" >&2
    echo "       pkgver must be digits and dots only; no hyphens, no suffixes" >&2
    exit 1
  fi
  ;;
snapshot)
  case "$ref" in
  [0-9a-f]*) : ;;
  *)
    echo "error: '$ref' does not look like a commit sha" >&2
    exit 1
    ;;
  esac

  # Read the crate version rather than hardcoding 0.5.0, so that when upstream
  # finally bumps Cargo.toml the snapshot version follows on its own.
  upstream_version="$(
    curl -fsSL "https://gitlab.com/xen-project/xen-guest-agent/-/raw/$ref/Cargo.toml" |
      awk -F'"' '/^version = /{print $2; exit}'
  )"

  if [ -z "$upstream_version" ]; then
    echo "error: could not read version from Cargo.toml at $ref" >&2
    exit 1
  fi

  # Alpine's pkgver cannot contain a hyphen, so "0.5.0-dev" becomes "0.5.0".
  # The _git<date> suffix already says it is a pre-release snapshot.
  pkgver="${upstream_version%%-*}_git${date_stamp}"
  ;;
*)
  echo "error: kind must be 'snapshot' or 'tag', got '$kind'" >&2
  exit 1
  ;;
esac

sed -i \
  -e "s/^pkgver=.*/pkgver=$pkgver/" \
  -e "s/^_commit=.*/_commit=$ref/" \
  APKBUILD

echo "APKBUILD stamped: kind=$kind pkgver=$pkgver _commit=$ref"
