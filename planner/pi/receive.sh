#!/bin/sh
# The only thing the PC's copying key may run on the Pi (see README): takes the game's three saved files, and each
# character's own AskBot file, as a .tar.gz.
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
# Characters: WTF/Account/<account>/<realm>/<character>/SavedVariables/AskBot.lua. find doesn't follow links.
(cd "$in" && find WTF/Account -mindepth 5 -maxdepth 5 -type f -path '*/SavedVariables/AskBot.lua') > "$in/characters"
while IFS= read -r f; do
    mkdir -p "$(dirname "$base/game/$f")"
    mv "$in/$f" "$base/game/$f"
done < "$in/characters"
echo "received $got"
[ "$got" -gt 0 ]
