#!/usr/bin/env bash
# 40.02 "Release artifacts": pack the release build (bench/release.sh output) for a release.
# Usage: bench/package.sh [--aarch64] VERSION [OUTDIR]   (OUTDIR default: pkg/, gitignored)
# Output: OUTDIR/finalwisp-VERSION-{x86_64,aarch64}-linux.tar.gz (one top directory: finalwisp, BUILDINFO, README.md,
#         LICENSE*/COPYING* if the repo has them) and OUTDIR/SHA256SUMS (the tarball, and the binary at its path inside
#         the tarball: `sha256sum -c SHA256SUMS` checks the download, and after `tar xf` the binary too).
# The tarball is reproducible for one build: sorted names, owner 0:0, mtime = the commit time, gzip -n. (BUILDINFO
# holds the build date, so two builds of one commit give two tarballs; the binary inside has the same md5.)
# Output:
#   pkg/finalwisp-VERSION-x86_64-linux.tar.gz
#   pkg/finalwisp-VERSION-aarch64-linux.tar.gz
# Fails if the build host's glibc is older than 2.34: below that the files/dns NSS modules are not built into
# libc and are dlopened from the host at runtime, which nss_builtin_only (main.rs) cannot prevent (70.12).
set -euo pipefail
ver=${1:?usage: bench/package.sh VERSION [OUTDIR] [--aarch64]}
shift
arch=x86_64
outdir=
for arg in "$@"; do
    case "$arg" in
        --aarch64)
            arch=aarch64
            ;;
        --x86_64)
            arch=x86_64
            ;;
        *)
            if [ -n "$outdir" ]; then
                echo "package.sh: unexpected argument '$arg'" >&2
                exit 2
            fi
            outdir=$arg
            ;;
    esac
done
case "$ver" in
    */* | *' '* | .* | '') echo "package.sh: bad version '$ver' (no '/', spaces or leading '.')" >&2; exit 1 ;;
esac
here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
root=$(git -C "$here" rev-parse --show-toplevel)
# Verify release version.
case "$ver" in
    v[0-9]*)
        cargo_ver=$(sed -n 's/^version = "\([^"]*\)".*/\1/p' \ "$root/server/Cargo.toml" | head -n1)
        [ "$ver" = "v$cargo_ver" ] || { echo "package.sh: tag $ver, but server/Cargo.toml says $cargo_ver" >&2; exit 1; }
        ;;
esac
target=x86_64-unknown-linux-gnu
[ "$arch" = aarch64 ] && target=aarch64-unknown-linux-gnu
outdir=$(readlink -m "${outdir:-$root/pkg}")
rel="$root/server/target/$target/release"
for f in finalwisp BUILDINFO; do
    [ -f "$rel/$f" ] || { echo "package.sh: $rel/$f missing: run bench/release.sh first" >&2; exit 1; }
done
# Verify binary matches BUILDINFO.
md5=$(md5sum "$rel/finalwisp" | awk '{print $1}')
grep -qx "md5: $md5" "$rel/BUILDINFO" || { echo "package.sh: BUILDINFO md5 does not match binary: rebuild" >&2; exit 1; }
grep -qx "git: $(git -C "$root" rev-parse HEAD)" "$rel/BUILDINFO" || { echo "package.sh: BUILDINFO is from another commit: rebuild" >&2; exit 1; }
grep -qx "dirty: no" "$rel/BUILDINFO" || { echo "package.sh: build was dirty (BUILDINFO): commit first" >&2; exit 1; }

name="finalwisp-$ver-$arch-linux"
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
mkdir -m 0755 "$stage/$name"
install -m 0755 "$rel/finalwisp" "$stage/$name/finalwisp"
install -m 0644 "$rel/BUILDINFO" "$root/README.md" "$stage/$name/"
for f in "$root"/LICENSE* "$root"/COPYING* "$root"/NOTICE; do
    [ -f "$f" ] && install -m 0644 "$f" "$stage/$name/"
done
mkdir -p "$outdir"
mtime=$(git -C "$root" log -1 --format=%ct)
tar -C "$stage" \--sort=name \--owner=0 \--group=0 \--numeric-owner \--mtime="@$mtime" \ -cf - "$name" | gzip -n -9 > "$outdir/$name.tar.gz"
(cd "$stage" && sha256sum "$name/finalwisp") > "$stage/sums"
(cd "$outdir" && sha256sum "$name.tar.gz") >> "$stage/sums"
mv "$stage/sums" "$outdir/SHA256SUMS-$arch"
echo "package.sh: $outdir/$name.tar.gz"
echo "package.sh: binary md5 $md5"
cat "$outdir/SHA256SUMS-$arch"
