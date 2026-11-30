#!/bin/sh
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
BASE_DEB_VERSION=$(dpkg-parsechangelog -l "$ROOT/debian/changelog" -S Version)
CHANGELOG_DATE=$(dpkg-parsechangelog -l "$ROOT/debian/changelog" -S Date)
DEB_VERSION=$BASE_DEB_VERSION
TARGET_SUFFIX=${TARGET_SUFFIX:-}
TARGET_DISTRIBUTION=${TARGET_DISTRIBUTION:-unstable}

if [ "${BASE_DEB_VERSION%%-*}" != "$VERSION" ]; then
    echo "VERSION ($VERSION) and debian/changelog ($BASE_DEB_VERSION) disagree." >&2
    exit 1
fi

case "$TARGET_SUFFIX" in
    '') ;;
    *[!A-Za-z0-9.+]*)
        echo "TARGET_SUFFIX contains unsupported characters: $TARGET_SUFFIX" >&2
        exit 2
        ;;
esac
if [ -n "$TARGET_SUFFIX" ]; then
    DEB_VERSION=${BASE_DEB_VERSION}~${TARGET_SUFFIX}
fi

UPSTREAM_DIR=${UPSTREAM_DIR:-$ROOT/upstream}
export UPSTREAM_DIR

for command in dpkg-buildpackage tar date; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "Required command not found: $command" >&2
        exit 1
    fi
done

"$ROOT/scripts/fetch.sh"

BUILD_DIR=${BUILD_DIR:-$ROOT/build}
ARTIFACT_DIR=${ARTIFACT_DIR:-$ROOT/artifacts}
mkdir -p "$BUILD_DIR" "$ARTIFACT_DIR"
BUILD_DIR=$(CDPATH='' cd -- "$BUILD_DIR" && pwd)
ARTIFACT_DIR=$(CDPATH='' cd -- "$ARTIFACT_DIR" && pwd)
SOURCE_DIR=$BUILD_DIR/openssh-pq-$VERSION
UPSTREAM_SOURCE_DIR=$BUILD_DIR/openssh-$VERSION

rm -rf "$SOURCE_DIR" "$UPSTREAM_SOURCE_DIR"
tar -xzf "$UPSTREAM_DIR/openssh-$VERSION.tar.gz" -C "$BUILD_DIR"
mv "$UPSTREAM_SOURCE_DIR" "$SOURCE_DIR"
cp -a "$ROOT/debian" "$ROOT/config" "$SOURCE_DIR/"
if [ "$DEB_VERSION" != "$BASE_DEB_VERSION" ] || \
    [ "$TARGET_DISTRIBUTION" != unstable ]; then
    sed -i \
        "1s|^openssh-pq ([^)]*) [^;]*;|openssh-pq ($DEB_VERSION) $TARGET_DISTRIBUTION;|" \
        "$SOURCE_DIR/debian/changelog"
fi

SOURCE_DATE_EPOCH=$(date --date="$CHANGELOG_DATE" +%s)
export SOURCE_DATE_EPOCH
export LC_ALL=C
export TZ=UTC
if [ -z "${DEB_BUILD_OPTIONS:-}" ]; then
    JOBS=$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '1\n')
    export DEB_BUILD_OPTIONS="parallel=$JOBS"
fi

(
    cd "$SOURCE_DIR"
    dpkg-buildpackage -us -uc -b
)

for extension in deb buildinfo changes; do
    for artifact in "$BUILD_DIR"/openssh-pq_"${DEB_VERSION}"_*."$extension"; do
        if [ -f "$artifact" ]; then
            cp "$artifact" "$ARTIFACT_DIR/"
        fi
    done
done

printf 'Packages written to %s:\n' "$ARTIFACT_DIR"
find "$ARTIFACT_DIR" -maxdepth 1 -type f -name '*.deb' -print
