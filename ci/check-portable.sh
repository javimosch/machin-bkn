#!/usr/bin/env bash
# check-portable.sh <mbkn> — two ways a static build has killed the server,
# both on a system older than the build's:
#   - a script fetching a hostname (a glibc build: SIGFPE, javimosch/machin#764)
#   - a script recursing 1000 deep (a musl build with default thread stacks:
#     segfault)
#
# A bare container cannot show the first: the crash needs a name-service plugin
# that a glibc binary loads from the host. Desktops ship one (mDNS), so each
# image gets libnss-mdns.
set -euo pipefail
bin="$(readlink -f "${1:?usage: check-portable.sh <mbkn>}")"
for image in ubuntu:22.04 ubuntu:24.04; do
    echo "== $image"
    docker run --rm -v "$bin:/mbkn:ro" "$image" bash -euc '
        { apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq libnss-mdns curl; } >/dev/null 2>&1 || exit 90
        grep -q "^hosts:.*mdns4_minimal" /etc/nsswitch.conf || exit 91
        cd /tmp
        export BKN_DATA=/tmp/p.db BKN_ADMIN_TOKEN=probe
        echo "function f(n){ return n<=0 ? 0 : 1+f(n-1) } function main(input){ return f(1000) }" > deep.js
        echo "function main(input){ try { bkn.http.fetch(\"http://nosuchhost.invalid/\"); } catch (e) {} return \"returned\" }" > look.js
        /mbkn script create deep --file deep.js >/dev/null
        /mbkn script create look --file look.js --allow-net nosuchhost.invalid >/dev/null
        /mbkn serve --port 7899 >serve.log 2>&1 &
        for i in $(seq 1 50); do curl -sf http://127.0.0.1:7899/_health >/dev/null && break; sleep 0.2; done
        for s in deep:1000 look:returned; do
            out=$(curl -s -m 30 -X POST -H "Authorization: Bearer probe" -d "{}" "http://127.0.0.1:7899/v1/script/${s%:*}/run") || true
            echo "  ${s%:*}: $out"
            case "$out" in *"\"value\":${s#*:}"*|*"\"value\":\"${s#*:}\""*) ;; *) echo "  expected value ${s#*:}"; exit 1 ;; esac
        done
        curl -sf http://127.0.0.1:7899/_health >/dev/null
    ' || { echo "::error::mbkn failed the portability check on $image (exit $?; 90/91: it could not be set up)"; exit 1; }
done
