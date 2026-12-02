#!/usr/bin/env bash
set -euo pipefail

incoming="$(realpath "${1:-incoming}")"
site="$(realpath -m "${2:-public}")"

mkdir -p "$site"
shopt -s nullglob
debs=("$incoming"/*.deb)

if ((${#debs[@]} == 0)); then
    echo "No .deb files found" >&2
    exit 1
fi

for deb in "${debs[@]}"; do
    version=$(dpkg-deb -f "$deb" Version)

    case "$version" in
        *~ubuntu24.04*) suite=noble ;;
        *~ubuntu26.04*) suite=resolute ;;
        *~deb13*)       suite=trixie ;;
        *)
            echo "Unknown distribution: $deb" >&2
            exit 1
            ;;
    esac

    mkdir -p "$site/pool/$suite"
    cp "$deb" "$site/pool/$suite/"
done

cd "$site"

valid_until=$(LC_ALL=C date -u -d '+7 days' '+%a, %d %b %Y %H:%M:%S UTC')

for suite in noble resolute trixie; do
    case "$suite" in
        noble|resolute) arches="amd64 arm64" ;;
        trixie)         arches="amd64 arm64 armhf" ;;
    esac

    for arch in $arches; do
        index="dists/$suite/main/binary-$arch"
        mkdir -p "$index"

        dpkg-scanpackages \
            --arch "$arch" \
            "pool/$suite" /dev/null \
            > "$index/Packages"

        gzip -n -9 < "$index/Packages" \
            > "$index/Packages.gz"
    done

    release="dists/$suite/Release"

    rm -f "$release" \
        "dists/$suite/InRelease" \
        "dists/$suite/Release.gpg"

    tmp_release=$(mktemp)

    apt-ftparchive \
        -o "APT::FTPArchive::Release::Origin=OpenSSH-PQ" \
        -o "APT::FTPArchive::Release::Label=OpenSSH-PQ" \
        -o "APT::FTPArchive::Release::Suite=$suite" \
        -o "APT::FTPArchive::Release::Codename=$suite" \
        -o "APT::FTPArchive::Release::Valid-Until=$valid_until" \
        -o "APT::FTPArchive::Release::Architectures=$arches" \
        -o "APT::FTPArchive::Release::Components=main" \
        release "dists/$suite" > "$tmp_release"

    mv "$tmp_release" "$release"

    # Sign the repository metadata with an elliptic curve key
    # I know i know but it's apt and they need it apparently.
    printf '%s\n' "$APT_KEY_PASSPHRASE" |
        gpg --batch --yes --pinentry-mode loopback \
        --passphrase-fd 0 --local-user "$APT_KEY_ID" \
        --clearsign \
        -o "dists/$suite/InRelease" "$release"

    printf '%s\n' "$APT_KEY_PASSPHRASE" |
        gpg --batch --yes --pinentry-mode loopback \
        --passphrase-fd 0 --local-user "$APT_KEY_ID" \
        --armor --detach-sign \
        -o "dists/$suite/Release.gpg" "$release"
done

# Publish the pubkey
gpg --export "$APT_KEY_ID" \
    > openssh-pq-archive-keyring.gpg

touch .nojekyll
echo '<h1>OpenSSH-PQ APT Repository</h1>' > index.html
