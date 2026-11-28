#!/usr/bin/env bash
# build-static.sh — the release build: a musl static mbkn, made in Alpine.
#
# A glibc --static binary is not portable: looking up a hostname makes it load
# the host's NSS modules and libc, and one built on Ubuntu 24.04 dies with
# SIGFPE on 22.04 (javimosch/machin#764). For mbkn that is a script's
# bkn.http.fetch taking the server down. A musl binary loads nothing.
#
#   ci/build-static.sh /path/to/machin /path/to/machin/framework <out-name>
#
# Needs docker. The compiler and framework come from the host.
set -euo pipefail
cd "$(dirname "$0")/.."
usage="usage: build-static.sh <machin> <framework-dir> <out-name>"
machin="$(readlink -f "${1:?$usage}")"
fw="$(readlink -f "${2:?$usage}")"
out="${3:?$usage}"
docker run --rm -v "$PWD:/src" -w /src -v "$machin:/usr/local/bin/machin:ro" \
    -v "$fw:/fw:ro" -e MACHIN_FW=/fw -e OUT="$out" -e OWNER="$(id -u):$(id -g)" \
    alpine:3.22 sh -euc '
        apk add -q bash coreutils git gcc musl-dev binutils linux-headers openssl-dev openssl-libs-static \
            sqlite-dev sqlite-static zlib-dev zlib-static zstd-dev zstd-static
        # a glibc-built QuickJS archive from an earlier host build must not be linked
        mv -f vendor/libbknqjs.a /tmp/ 2>/dev/null || true
        trap "mv -f vendor/libbknqjs.a /tmp/ 2>/dev/null || true; chown -R $OWNER ." EXIT
        # musl gives a new thread 128 KB of stack, and every goroutine is a
        # thread: a script recursing 1000 deep segfaulted the server. musl takes
        # its default from the stack-size link setting; 8 MB is what the glibc
        # builds had. machin links through $CC.
        printf "#!/bin/sh\nexec gcc \"\$@\" -Wl,-z,stack-size=8388608\n" > /usr/local/bin/cc-bigstack
        chmod +x /usr/local/bin/cc-bigstack
        CC=cc-bigstack ./build.sh cmd/serve.mfl -o "$OUT"
        readelf -lW "$OUT" | grep -q "GNU_STACK.*0x800000 " || { echo "thread stack size was not applied" >&2; exit 1; }
    '
