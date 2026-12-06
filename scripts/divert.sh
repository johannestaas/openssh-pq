#!/bin/bash
set -euo pipefail

if ! which dpkg-divert >/dev/null; then
    echo "missing dpkg-divert"
    exit 1
fi

function divert-bin() {
    local usrbinpqpath="/usr/bin/${bin}-pq"
    local usrbinpath="/usr/bin/${bin}"
    if [ -x "${usrbinpqpath}" ]; then
        echo " + diverting ${usrbinpqpath}"
        sudo dpkg-divert --local --rename --add "${usrbinpath}"
        sudo ln -s "${usrbinpqpath}" "${usrbinpath}"
        echo "   linked to ${usrbinpath}"
    else
        echo " - missing ${usrbinpqpath}"
    fi
}

for bin in ssh ssh-add ssh-agent ssh-keygen ssh-keyscan scp sftp; do
    divert-bin "$bin"
done

echo 'You might want to add this to your ~/.ssh/config (otherwise ssh defaults to port 3322):'
echo 'Host *
    Port 22
    AddKeysToAgent yes
    # These may need to be manually added to specific ~/.ssh/config entries
    # (or: rsa-sha2-512 , rsa-sha2-256 )
    # HostKeyAlgorithms ssh-ed25519
    # PubkeyAcceptedAlgorithms ssh-ed25519
'
