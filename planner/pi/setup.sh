#!/bin/sh
# Run once on the Pi, as the normal user (no root): makes the Alpine folder run.sh uses and the systemd user service.
set -e
base=$HOME/askbot
file=alpine-minirootfs-3.25.1-armv7.tar.gz
sum=8613f913a130001b88e2477f6c032da5c170eb7854aff9a5f3e25c6225235469
mkdir -p "$base/app" "$base/planner" "$base/game" "$base/data"
cd "$base"
if [ ! -e alpine/usr/bin/luajit ]; then
    curl -fsS -o "$file" "https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/armv7/$file"
    echo "$sum  $file" | sha256sum -c -
    mkdir -p alpine
    tar -xzf "$file" -C alpine --no-same-owner
    rm "$file"
    unshare --user --map-root-user --mount sh -c 'mount --rbind /proc alpine/proc && mount --rbind /dev alpine/dev \
        && cat /etc/resolv.conf > alpine/etc/resolv.conf \
        && /usr/sbin/chroot alpine /sbin/apk add --no-cache libstdc++ libgcc luajit ca-certificates'
    mkdir -p alpine/srv/app alpine/srv/planner alpine/srv/game alpine/srv/data
fi
mkdir -p "$HOME/.config/systemd/user"
cp askbot-planner.service "$HOME/.config/systemd/user/"
chmod +x run.sh
loginctl enable-linger # Start at boot, not at login.
systemctl --user daemon-reload
systemctl --user enable askbot-planner.service
