#!/bin/sh
# Starts the planner inside its own small Alpine Linux folder. Raspbian 11's C library is too old for .NET 10, and this
# needs no root and changes nothing in the system. systemd runs it (askbot-planner.service).
set -e
if [ "$1" != inside ]; then exec unshare --user --map-root-user --mount "$0" inside; fi
base=$(dirname "$(readlink -f "$0")")
root=$base/alpine
mount --rbind /proc "$root/proc"
mount --rbind /sys "$root/sys"
mount --rbind /dev "$root/dev"
mount --bind /etc/resolv.conf "$root/etc/resolv.conf"
for d in app planner game data; do mount --bind "$base/$d" "$root/srv/$d"; done
exec /usr/sbin/chroot "$root" /usr/bin/env -i PATH=/usr/bin:/bin HOME=/root XDG_DATA_HOME=/srv/data TZ=UTC \
    DOTNET_EnableDiagnostics=0 /srv/app/AskBotPlanner
