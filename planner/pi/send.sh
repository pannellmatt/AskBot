#!/bin/sh
# Run on the PC (Git Bash): copies what the planner reads to the Pi, which then rebuilds by itself.
#   sh send.sh ["<...>/_forever_"]          the game's saved files
#   sh send.sh --all ["<...>/_forever_"]    also the addons' data and the planner's pages and scripts
set -e
all=; if [ "$1" = --all ]; then all=1; shift; fi
wow=${1:-/c/Program Files (x86)/World of Warcraft/_forever_}
here=$(cd "$(dirname "$0")/.." && pwd)
host=${ASKBOT_PI:-pi}
# Unpacked beside the old files and then moved, so the planner never reads half a file. tar keeps the times.
receive='set -e; cd ~/askbot; rm -r incoming 2>/dev/null || true; mkdir incoming; tar -xzf - -C incoming; cd incoming; find . -type d -exec mkdir -p "../$0/{}" \;; find . -type f -exec mv {} "../$0/{}" \;; cd ..; rm -r incoming'
cd "$wow"
for f in WTF/Account/*/SavedVariables/AuctionDB.lua WTF/Account/*/SavedVariables/Auctionator.lua WTF/Account/*/SavedVariables/AskBot.lua WTF/Account/*/*/*/SavedVariables/AskBot.lua; do
    [ -f "$f" ] && printf '%s\n' "$f"
done > "${TMPDIR:-/tmp}/askbot-send.txt"
[ -z "$all" ] || printf '%s\n' Interface/AddOns/ForeverRecipes Interface/AddOns/ForeverDB Interface/AddOns/ForeverDB_Full >> "${TMPDIR:-/tmp}/askbot-send.txt"
# AuctionFlip is optional: what disenchanting gives.
[ -z "$all" ] || for f in Interface/AddOns/AuctionFlip/Data/DisenchantBands.lua Interface/AddOns/AuctionFlip/Data/NoDisenchant.lua; do
    [ ! -f "$f" ] || printf '%s\n' "$f" >> "${TMPDIR:-/tmp}/askbot-send.txt"
done
tar -czf - -T "${TMPDIR:-/tmp}/askbot-send.txt" | ssh "$host" "sh -c '$receive' game"
if [ -n "$all" ]; then
    cd "$here"
    tar -czf - *.html engine.js farm.js status.js gear.json build.lua build_world.lua LICENSES.txt | ssh "$host" "sh -c '$receive' planner"
fi
echo Sent.
