#!/bin/sh
# Run inside alpine:3.24 (or edge) with this directory mounted at /work.
set -eu
apk update -q
apk add -q alpine-sdk atools sudo
adduser -D builder && addgroup builder abuild
echo 'builder ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/builder
cp -r /work/testing /home/builder/ && chown -R builder /home/builder/testing
su builder -c 'cd ~/testing/xen-guest-agent && abuild-keygen -ainq >/dev/null 2>&1 && abuild checksum && apkbuild-lint APKBUILD; echo LINT-RC=$?; abuild -r'
cp /home/builder/testing/xen-guest-agent/APKBUILD /work/testing/xen-guest-agent/APKBUILD
mkdir -p /work/out && cp -r /home/builder/.local/share/abuild/testing/* /work/out/
# install test in the same container
apk add -q --allow-untrusted /work/out/$(apk --print-arch)/xen-guest-agent-0*.apk /work/out/$(apk --print-arch)/xen-guest-agent-openrc-*.apk
echo "--- installed"; apk info -e xen-libs xen-guest-agent xen-guest-agent-openrc
ldd /usr/sbin/xen-guest-agent; /usr/sbin/xen-guest-agent --help | head -3
apk info -L xen-guest-agent-openrc
