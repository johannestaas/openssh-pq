#!/bin/bash
set -euo pipefail

if ! which dpkg-divert >/dev/null; then
    echo "missing dpkg-divert"
    echo "(which means you likely never diverted in the first place and dont need to run this)"
    exit 1
fi

function undivert-bin() {
    local usrbinpqpath="/usr/bin/${bin}-pq"
    local usrbinpath="/usr/bin/${bin}"
    if [ "$(readlink "${usrbinpath}")" = "${usrbinpqpath}" ]; then
        echo " + un-diverting ${usrbinpqpath}"
        sudo rm "${usrbinpath}"
        sudo dpkg-divert --local --rename --remove "${usrbinpath}"
        echo "   unlinked ${usrbinpath}"
    else
            echo " - missing ${usrbinpqpath} link in ${usrbinpath}"
    fi
}

for bin in ssh ssh-add ssh-agent ssh-keygen ssh-keyscan scp sftp; do
    undivert-bin "$bin"
done
