#!/bin/sh
# Stamp the ref being built into the APKBUILD.
#
# Usage: scripts/set-version.sh <kind> <ref> [YYYYMMDD]
#          kind = snapshot   ref = full commit sha of upstream main
#          kind = tag        ref = upstream tag name, e.g. 0.5.0
#
# Snapshots use aports' convention, <last-release>_git<date>, where
# <last-release> is the newest plain numeric upstream TAG, not the crate
# version in Cargo.toml. That distinction is the entire point. apk treats _git
# as a post-release suffix, so it orders
#
#   0.4.0  <  0.4.0_git20260813  <  0.4.0_git20260901  <  0.5.0
#
# and the day upstream tags a real 0.5.0, `apk upgrade` moves every guest off
# our snapshots with nobody intervening. Basing snapshots on Cargo.toml's
# "0.5.0-dev" instead, as this script did until 2026-11-29, produces
# 0.5.0_git<date>, which apk orders ABOVE 0.5.0 (`apk version -t` prints ">"),
# so guests would never have left the stopgap. Tags stamp the bare version.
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

  # The newest plain numeric tag, compared as versions. Pre-release tags
  # (0.5.0-rc1) are skipped: they are not valid pkgvers, and the release they
  # precede is the one the snapshots must stay below.
  last_release="$(
    curl -fsSL "https://gitlab.com/api/v4/projects/xen-project%2Fxen-guest-agent/repository/tags?per_page=100" |
      jq -r '.[].name' | sed 's/^v//' | grep -E '^[0-9]+(\.[0-9]+)*$' | sort -V | tail -1
  )"

  if [ -z "$last_release" ]; then
    echo "error: could not determine the newest upstream release tag" >&2
    exit 1
  fi

  pkgver="${last_release}_git${date_stamp}"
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
