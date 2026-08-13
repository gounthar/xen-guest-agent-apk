#!/bin/sh
# Resolve the current head of upstream's default branch, and decide whether
# there is anything to build.
#
# Writes three values to $GITHUB_OUTPUT (or stdout when run by hand):
#   sha      full commit id of upstream HEAD
#   short    first 12 characters, for logs and release notes
#   changed  true when it differs from .last-built-sha, false otherwise
#
# Note the branch: upstream's default is `main`, not `master`. Getting this
# wrong does not error, it silently resolves nothing.
set -eu

PROJECT="xen-project%2Fxen-guest-agent"
BRANCH="${UPSTREAM_BRANCH:-main}"
API="https://gitlab.com/api/v4/projects/$PROJECT/repository/branches/$BRANCH"

if ! command -v jq >/dev/null 2>&1; then
  echo "error: jq is required" >&2
  exit 1
fi

response="$(curl -fsSL "$API")" || {
  echo "error: could not reach the GitLab API for $BRANCH" >&2
  exit 1
}

sha="$(printf '%s' "$response" | jq -r '.commit.id')"

# A missing branch returns valid JSON with a message field, not an HTTP error,
# so -f above does not catch it. Check the shape of what came back.
case "$sha" in
[0-9a-f][0-9a-f]*) : ;;
*)
  echo "error: no commit id for branch '$BRANCH' - does it exist?" >&2
  printf '%s\n' "$response" >&2
  exit 1
  ;;
esac

short="$(printf '%s' "$sha" | cut -c1-12)"

last=""
[ -f .last-built-sha ] && last="$(tr -d '[:space:]' <.last-built-sha)"

if [ "$sha" = "$last" ]; then
  changed=false
  echo "upstream $BRANCH is $short, unchanged since the last build - nothing to do"
else
  changed=true
  echo "upstream $BRANCH moved: ${last:-<no previous build>} -> $short"
fi

out="${GITHUB_OUTPUT:-/dev/stdout}"
{
  echo "sha=$sha"
  echo "short=$short"
  echo "changed=$changed"
} >>"$out"
