#!/bin/sh
# Decide what, if anything, to build.
#
# Two things upstream can do that we care about, in priority order:
#
#   1. Publish a new TAG. That is a real release and gets a permanent,
#      versioned GitHub release of its own. It also supersedes every snapshot,
#      because snapshots are <last-tag>_git<date> and apk orders
#      0.4.0_git<date> below 0.5.0.
#   2. Move `main`. That gets a rolling snapshot, overwritten each time.
#
# A tag wins when both happened in the same window: the release matters more,
# and the snapshot will be picked up by the next run if main is still ahead.
#
# Writes to $GITHUB_OUTPUT (or stdout when run by hand):
#   kind     tag | snapshot | none
#   ref      the tag name, or the full commit id of main
#   short    something loggable
#   changed  true when there is anything to build
#
# Note the branch: upstream's default is `main`, not `master`. Getting this
# wrong does not error, it silently resolves nothing.
set -eu

PROJECT="xen-project%2Fxen-guest-agent"
BRANCH="${UPSTREAM_BRANCH:-main}"
API="https://gitlab.com/api/v4/projects/$PROJECT"

# 0.4.0 is the newest tag and it CANNOT be rebuilt from its own sources: the
# lockfile pins time 0.3.31, which no longer compiles. Building it would need a
# `cargo update` that defeats --locked. So the tag path deliberately ignores
# everything up to and including 0.4.0 and waits for a genuinely newer release.
# Raise this only if a tag at or below it becomes buildable.
MIN_TAG="${MIN_BUILDABLE_TAG:-0.4.0}"

command -v jq >/dev/null 2>&1 || {
  echo "error: jq is required" >&2
  exit 1
}

emit() {
  out="${GITHUB_OUTPUT:-/dev/stdout}"
  {
    echo "kind=$1"
    echo "ref=$2"
    echo "short=$3"
    echo "changed=$4"
  } >>"$out"
}

read_state() {
  [ -f "$1" ] || return 0
  tr -d '[:space:]' <"$1"
}

# ---------------------------------------------------------------- tags first

tags_json="$(curl -fsSL "$API/repository/tags?order_by=version&sort=desc")" || {
  echo "error: could not list upstream tags" >&2
  exit 1
}

newest_tag="$(printf '%s' "$tags_json" | jq -r '.[0].name // empty')"
last_tag="$(read_state .last-built-tag)"

# Strictly greater than, never merely different. `!=` would happily build an
# OLDER tag pushed after a newer one, which would downgrade the published
# repository, and it relies on order_by=version being honoured to avoid that.
# Comparing versions ourselves does not.
newer_than() {
  [ -n "$1" ] || return 1
  [ -z "$2" ] && return 0
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]
}

if [ -n "$newest_tag" ]; then
  if ! newer_than "$newest_tag" "$MIN_TAG"; then
    echo "newest tag $newest_tag is not above $MIN_TAG - not buildable, ignoring"
  elif ! newer_than "$newest_tag" "$last_tag"; then
    echo "newest tag $newest_tag is not newer than the last built (${last_tag:-none})"
  # Only plain numeric tags. Alpine's pkgver forbids a hyphen, so a pre-release
  # like 0.5.0-rc1 would stamp an invalid version and fail abuild EVERY morning
  # without ever falling through to the snapshot path. That is the same trap the
  # MIN_TAG guard exists to avoid, so it gets the same treatment: skip and log.
  elif ! printf '%s' "${newest_tag#v}" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
    echo "tag $newest_tag is not a plain numeric version - skipping the tag path"
    echo "  (pre-release and dated tags need a deliberate mapping to pkgver)"
  else
    echo "new upstream tag: $newest_tag (last built: ${last_tag:-none})"
    emit tag "$newest_tag" "$newest_tag" true
    exit 0
  fi
fi

# ------------------------------------------------------------ then main HEAD

branch_json="$(curl -fsSL "$API/repository/branches/$BRANCH")" || {
  echo "error: could not reach the GitLab API for $BRANCH" >&2
  exit 1
}

sha="$(printf '%s' "$branch_json" | jq -r '.commit.id // empty')"

# A missing branch returns valid JSON with a message field, not an HTTP error,
# so curl -f above does not catch it. Check the shape of what came back.
case "$sha" in
[0-9a-f][0-9a-f]*) : ;;
*)
  echo "error: no commit id for branch '$BRANCH' - does it exist?" >&2
  printf '%s\n' "$branch_json" >&2
  exit 1
  ;;
esac

short="$(printf '%s' "$sha" | cut -c1-12)"
last_sha="$(read_state .last-built-sha)"

# Note that `kind` and `ref` are emitted either way, and only `changed`
# reports whether there is new work. A pull request wants to build the recipe
# against *something* even when upstream has not moved, so it ignores
# `changed` and uses the ref regardless. Emitting kind=none here instead would
# leave that case with nothing to build and an empty ref to trip over.
if [ "$sha" = "$last_sha" ]; then
  echo "upstream $BRANCH is $short, unchanged since the last build - nothing to do"
  emit snapshot "$sha" "$short" false
else
  echo "upstream $BRANCH moved: ${last_sha:-<no previous build>} -> $short"
  emit snapshot "$sha" "$short" true
fi
