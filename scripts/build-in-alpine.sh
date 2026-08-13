#!/bin/sh
# Build the APKBUILD inside a clean Alpine container. Runs as root in CI; the
# actual abuild steps drop to an unprivileged builder, which is what abuild
# expects.
#
# Expects the working directory to be a checkout with APKBUILD already stamped
# by scripts/set-version.sh.
#
# Environment:
#   ABUILD_PRIVKEY   PEM private key used to sign packages (required)
#   ABUILD_KEYNAME   file name of the key, e.g. gounthar@gmail.com-6716d6a1.rsa
#   OUTDIR           where the .apk files land (default /work/out)
set -eu

: "${ABUILD_PRIVKEY:?ABUILD_PRIVKEY is required}"
: "${ABUILD_KEYNAME:?ABUILD_KEYNAME is required}"
OUTDIR="${OUTDIR:-/work/out}"

echo "### alpine $(cat /etc/alpine-release) on $(apk --print-arch)"

# `apk update` is not optional here, and its absence does not look like an
# error. `apk add --no-cache` fetches an index and then discards it, so a
# later `apk search` finds nothing and reports every package as missing --
# a false negative that reads exactly like a genuinely unavailable package.
apk update >/dev/null
apk add alpine-sdk sudo curl >/dev/null

# Fail early if a build dep is genuinely missing for this architecture, which
# is a real risk on aarch64. The index is present by now, so an empty result
# here means what it says.
for dep in cargo cargo-auditable clang-dev xen-dev xen-libs; do
  if [ -z "$(apk search -x "$dep")" ]; then
    echo "error: $dep not found in the index for $(apk --print-arch)" >&2
    echo "       (repositories: $(tr '\n' ' ' </etc/apk/repositories))" >&2
    exit 1
  fi
done

adduser -D builder 2>/dev/null || true
addgroup builder abuild 2>/dev/null || true
echo "builder ALL=(ALL) NOPASSWD: ALL" >>/etc/sudoers

mkdir -p "$OUTDIR" /home/builder/.abuild
printf '%s\n' "$ABUILD_PRIVKEY" >"/home/builder/.abuild/$ABUILD_KEYNAME"
chmod 600 "/home/builder/.abuild/$ABUILD_KEYNAME"

# abuild reads the key path from its own config, not from the environment.
echo "PACKAGER_PRIVKEY=/home/builder/.abuild/$ABUILD_KEYNAME" \
  >/home/builder/.abuild/abuild.conf

# abuild-sign looks for the public half NEXT TO the private key, deriving the
# name as <privkey>.pub. Writing it only to /etc/apk/keys gets you
# "abuild-sign: ...rsa.pub: File not found" at the very end of an otherwise
# successful build, which is an expensive way to find out.
openssl rsa -in "/home/builder/.abuild/$ABUILD_KEYNAME" -pubout \
  -out "/home/builder/.abuild/${ABUILD_KEYNAME}.pub" 2>/dev/null

# apk inside this container also has to trust it, and the published repository
# needs a copy for consumers.
cp "/home/builder/.abuild/${ABUILD_KEYNAME}.pub" "/etc/apk/keys/"
cp "/home/builder/.abuild/${ABUILD_KEYNAME}.pub" "$OUTDIR/"

chown -R builder /home/builder/.abuild "$OUTDIR" .

echo "### regenerate checksums for the stamped snapshot"
su builder -c 'abuild -F checksum'

echo "### build"
su builder -c "REPODEST=$OUTDIR abuild -F -r"

echo "### built:"
find "$OUTDIR" -name '*.apk' -exec ls -l {} \;

# Guard against the failure that started all of this: a glibc binary is
# useless on Alpine, and it would install without complaint and then not run.
# Redirected from a file rather than piped: a `while read` on the right-hand
# side of a pipe runs in a subshell, where the `exit 1` below would abort that
# subshell and let the build report success anyway.
find "$OUTDIR" -name 'xen-guest-agent-0*.apk' >/tmp/built-apks.txt
while IFS= read -r apk_file; do
  work="$(mktemp -d)"
  tar -xzf "$apk_file" -C "$work" 2>/dev/null || true
  bin="$work/usr/sbin/xen-guest-agent"
  [ -f "$bin" ] || continue
  echo "### $apk_file"
  file "$bin"
  if ! file "$bin" | grep -q 'musl'; then
    echo "error: $apk_file is not musl-linked" >&2
    exit 1
  fi
  # -o, because the Rust binary's string table comes out as one enormous line
  # and a plain grep prints the whole thing.
  echo "--- dlopen()ed at runtime (must list libxenstore):"
  soname="$(strings "$bin" | grep -oiE 'libxenstore[0-9]*\.so[0-9.]*' | sort -u)"
  if [ -z "$soname" ]; then
    echo "error: no libxenstore soname in $apk_file - the agent could not" >&2
    echo "       dlopen() xenstore at runtime, so it would start and do nothing" >&2
    exit 1
  fi
  printf '%s\n' "$soname"
done </tmp/built-apks.txt
