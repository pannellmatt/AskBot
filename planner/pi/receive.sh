#!/bin/sh
# The only thing the PC's copying key may run on the Pi (see README): takes the game's three saved files as a .tar.gz.
set -e
umask 077
ulimit -f 600000 # No file over 300 MB.
base=$HOME/askbot
in=$(mktemp -d "$base/incoming.XXXXXX")
trap 'rm -r "$in"' EXIT
head -c 100000000 | tar -xzf - -C "$in" --no-same-owner --wildcards 'WTF/Account/*/SavedVariables/*.lua'
got=0
for name in AuctionDB Auctionator AskBot; do
    for f in "$in"/WTF/Account/*/SavedVariables/$name.lua; do
        if [ ! -f "$f" ] || [ -L "$f" ]; then continue; fi
        to=$base/game/${f#"$in"/}
        mkdir -p "$(dirname "$to")"
        mv "$f" "$to"
        got=$((got + 1))
    done
done
echo "received $got"
[ "$got" -gt 0 ]
