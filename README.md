# xen-guest-agent, packaged for Alpine

Unofficial Alpine `.apk` packages for the Rust
[`xen-guest-agent`](https://gitlab.com/xen-project/xen-guest-agent), built from
upstream `main` and published as a signed apk repository.

**This is a stopgap, not a product.** It is not maintained by Vates, it is not
supported by anyone, and it exists only because no distribution packages
`xen-guest-agent` yet. The moment upstream tags a real release and it reaches
aports, this repository should be deleted and you should use the distro
package. Nothing here is a substitute for that.

## Why it exists

`xen-guest-agent` is packaged by **no distribution** — not Alpine, not Debian,
not Fedora. Upstream publishes a Linux x86-64 binary, but it is glibc-linked
(`libc.so.6`, `libpthread.so.0`), so it cannot run on musl at all. The upstream
GitLab package registry holds `deb-amd64` entries only.

The practical consequence: any Alpine image that wants the agent has to compile
Rust from source. In
[`disruptivemindseu/xcpng-template-builder`](https://github.com/disruptivemindseu/xcpng-template-builder)
that costs about nine minutes on every single template build. With a hosted
`.apk`, the same step becomes a `wget` and an `apk add` in the chroot — exactly
what the Debian templates already do with a `.deb`.

## Using it

Add the signing key and the repository, then install normally:

```sh
wget -O /etc/apk/keys/gounthar@gmail.com-6a7df537.rsa.pub \
  https://gounthar.github.io/xen-guest-agent-apk/gounthar@gmail.com-6a7df537.rsa.pub

echo "https://gounthar.github.io/xen-guest-agent-apk/v3.24/main" \
  >> /etc/apk/repositories

apk update
apk add xen-guest-agent xen-guest-agent-openrc
rc-update add xen-guest-agent default
```

Swap `v3.24` for `v3.23` if that is what you are on. Both are built, for
`x86_64` and `aarch64`.

If you would rather not trust a third-party key, the same files are attached to
the [`snapshot`](../../releases/tag/snapshot) release and install with
`apk add --allow-untrusted ./xen-guest-agent-*.apk`. You lose the upgrade path.

### Do not run it alongside `xe-guest-utilities`

Both agents write the same xenstore keys. The OpenRC service declares
`before xe-guest-utilities`, but the right answer is to remove the Go tools
rather than order them.

## What gets built, and when

A scheduled job asks GitLab once a day what upstream has done. GitLab cannot
webhook into GitHub, so polling is the only option. Two things can happen, and
a tag wins if both did:

**A new tag** — a real upstream release. It gets its own permanent GitHub
release (`v0.5.0`), which is never overwritten, and it lands in the apk
repository where it supersedes every snapshot automatically.

**`main` moved** — the rolling snapshot rebuilds. The `snapshot` release is
replaced, so do not pin to it.

If neither happened, nothing runs at all: no build, no release churn, no commit.

Tags at or below **0.4.0 are deliberately ignored**, because 0.4.0 cannot be
rebuilt from its own sources (see below) and building it would fail every day
forever. Raise `MIN_BUILDABLE_TAG` in `scripts/resolve-upstream.sh` only if
that changes.

| | |
|---|---|
| Upstream branch | `main` (**not** `master` — that branch does not exist) |
| Alpine releases | 3.23, 3.24 |
| Architectures | `x86_64`, `aarch64` (native runners, no qemu) |
| Version scheme | `<last upstream tag>_git<date>`, today `0.4.0_git<date>` |

The version scheme is doing real work. apk treats `_git` as a post-release
suffix, so it orders `0.4.0_git20261129 < 0.4.0_git20261201 < 0.5.0`, and on the
day upstream tags an actual 0.5.0, `apk upgrade` moves every guest off these
snapshots and onto the real release without anyone intervening. That property is
what makes this a stopgap rather than a fork.

### Installed a build before 2026-11-29? Run `apk upgrade -a` once

Until 2026-11-29 snapshots were labelled `0.5.0_git<date>`, from the crate's
`0.5.0-dev` version. apk orders that **above** a real `0.5.0`, so those guests
would never have upgraded to the release. Snapshots are now labelled from the
last upstream tag, which is a lower version than what those guests have, and a
plain `apk upgrade` keeps the higher installed one. Step down once:

```sh
apk update && apk upgrade -a
```

Measured on `alpine:3.24`: with `0.5.0_git20260813-r0` installed, `apk upgrade`
left it in place and `apk upgrade -a` reported
`Downgrading xen-guest-agent (0.5.0_git20260813-r0 -> 0.4.0_git20261128-r0)`.
After that, ordinary upgrades work again.

## Why it is not in aports

It should be, and that is the better fix — it would help everyone rather than
just us. Two things are in the way.

The blocker is that **`0.4.0` is the only tag, and it cannot be rebuilt from its
own sources.** Its `Cargo.lock` pins `time 0.3.31`, which no longer compiles on
a current rustc (`error[E0282]: type annotations needed for Box<_>`, fixed
upstream in `time` 0.3.35). Working around that needs a `cargo update -p time`
in `prepare()`, which an aports reviewer would rightly reject. This repository
sidesteps it by building `main`, which pins `0.3.47` and builds clean under
`--locked` — but a snapshot is not what aports wants either.

So the real prerequisite is upstream cutting `0.5.0`. Yann Dirson is the
maintainer and sole tagger.

## Two build requirements documented nowhere upstream

Both were found by building, and both are load-bearing:

- **`clang-dev`** — `xenstore-sys` runs bindgen, which panics with "Unable to
  find libclang" without it. Upstream MR
  [!93](https://gitlab.com/xen-project/xen-guest-agent/-/merge_requests/93)
  (pure-Rust xenstore) would remove this need, but it is a conflicted draft
  from November 2024.
- **`xen-libs` is a runtime dependency, not a build one.** The agent
  `dlopen()`s libxenstore, so abuild's ELF scan cannot discover it and it has
  to be declared by hand in `depends`.

## Layout

| Path | |
|---|---|
| `APKBUILD` | the recipe; `pkgver` and `_commit` are stamped per build |
| `xen-guest-agent.initd` | OpenRC service |
| `scripts/resolve-upstream.sh` | asks GitLab for new tags, then for `main` |
| `scripts/set-version.sh` | stamps the tag or snapshot version into `APKBUILD` |
| `scripts/build-in-alpine.sh` | abuild inside a clean Alpine container |
| `scripts/make-index.sh` | assembles and signs the apk repository |
| `.last-built-sha` | the `main` commit the current snapshot came from |
| `.last-built-tag` | the newest upstream tag already released here |

## Licence

The packaging in this repository is MIT. `xen-guest-agent` itself is
AGPL-3.0-only and belongs to its authors.
