#!/bin/sh

# Run only in a disposable VM or container. This installs the package, creates
# a temporary system account, and starts sshd-pq when systemd is unavailable.
set -eu

if [ "$(id -u)" -ne 0 ]; then
    echo "Run this integration test as root in a disposable environment." >&2
    exit 1
fi
if [ "$#" -ne 1 ]; then
    echo "Usage: $0 /absolute/or/relative/path/to/openssh-pq_ARCH.deb" >&2
    exit 2
fi
if dpkg-query -W openssh-pq >/dev/null 2>&1; then
    echo "openssh-pq is already installed; use a clean test environment." >&2
    exit 1
fi

PACKAGE_DIR=$(CDPATH='' cd -- "$(dirname -- "$1")" && pwd)
PACKAGE=$PACKAGE_DIR/$(basename -- "$1")
if [ ! -f "$PACKAGE" ]; then
    echo "Package not found: $PACKAGE" >&2
    exit 1
fi

TEST_USER=openssh-pq-test
TEST_PORT=${TEST_PORT:-3322}
case "$TEST_PORT" in
    ''|*[!0-9]*)
        echo "TEST_PORT must be numeric." >&2
        exit 2
        ;;
esac
if getent passwd "$TEST_USER" >/dev/null; then
    echo "Test account already exists: $TEST_USER" >&2
    exit 1
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/openssh-pq-test.XXXXXX")
DAEMON_PID=
CREATED_USER=0
CREATED_POLICY=0

cleanup() {
    status=$?
    trap - EXIT
    if [ -n "$DAEMON_PID" ]; then
        kill "$DAEMON_PID" 2>/dev/null || true
        wait "$DAEMON_PID" 2>/dev/null || true
    fi
    if [ "$CREATED_USER" -eq 1 ]; then
        userdel --remove "$TEST_USER" >/dev/null 2>&1 || \
            userdel "$TEST_USER" >/dev/null 2>&1 || true
    fi
    if [ "$CREATED_POLICY" -eq 1 ]; then
        rm -f /usr/sbin/policy-rc.d
    fi
    rm -rf "$WORK"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

RUNNING_SYSTEMD=0
if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    RUNNING_SYSTEMD=1
fi

# Prevent package installation from trying to start systemd in a container.
if [ "$RUNNING_SYSTEMD" -eq 0 ] && [ ! -e /usr/sbin/policy-rc.d ]; then
    cat > /usr/sbin/policy-rc.d <<'EOF'
#!/bin/sh
exit 101
EOF
    chmod 0755 /usr/sbin/policy-rc.d
    CREATED_POLICY=1
fi

export DEBIAN_FRONTEND=noninteractive

# Build a lower-version baseline from the same package so every target can test
# the maintainer-script install and upgrade paths without a previous release.
PACKAGE_VERSION=$(dpkg-deb -f "$PACKAGE" Version)
BASE_VERSION=${PACKAGE_VERSION}~ci0
BASE_PACKAGE=$WORK/openssh-pq-base.deb
dpkg --compare-versions "$BASE_VERSION" lt "$PACKAGE_VERSION"
dpkg-deb -R "$PACKAGE" "$WORK/base-package"
sed -i "s/^Version: .*/Version: $BASE_VERSION/" \
    "$WORK/base-package/DEBIAN/control"
dpkg-deb -b "$WORK/base-package" "$BASE_PACKAGE"

printf 'Testing package installation: %s\n' "$BASE_VERSION"
apt-get install -y "$BASE_PACKAGE"
test "$(dpkg-query -W -f='${Version}' openssh-pq)" = "$BASE_VERSION"

HOST_KEY=/etc/ssh-pq/ssh_host_mldsa44_ed25519_key
BASE_HOST_KEY_SUM=$(sha256sum "$HOST_KEY")

printf 'Testing package upgrade: %s -> %s\n' "$BASE_VERSION" "$PACKAGE_VERSION"
apt-get install -y "$PACKAGE"
test "$(dpkg-query -W -f='${Version}' openssh-pq)" = "$PACKAGE_VERSION"
test "$BASE_HOST_KEY_SUM" = "$(sha256sum "$HOST_KEY")"
printf 'Package installation and upgrade tests passed.\n'

test -s "$HOST_KEY"
test -s "$HOST_KEY.pub"
test "$(stat -c '%a' "$HOST_KEY")" = 600
/usr/sbin/sshd-pq -t -f /etc/ssh-pq/sshd_config

/usr/bin/ssh-pq -G -p "$TEST_PORT" "$TEST_USER@127.0.0.1" \
    > "$WORK/client.conf"
grep -Ei '^kexalgorithms mlkem768x25519-sha256$' "$WORK/client.conf"
grep -Ei '^hostkeyalgorithms ssh-mldsa44-ed25519$' "$WORK/client.conf"
grep -Ei '^pubkeyacceptedalgorithms ssh-mldsa44-ed25519$' "$WORK/client.conf"

/usr/sbin/sshd-pq -T -f /etc/ssh-pq/sshd_config > "$WORK/server.conf"
grep -Ei '^port 3322$' "$WORK/server.conf"
grep -Ei '^kexalgorithms mlkem768x25519-sha256$' "$WORK/server.conf"
grep -Ei '^hostkeyalgorithms ssh-mldsa44-ed25519$' "$WORK/server.conf"
grep -Ei '^pubkeyacceptedalgorithms ssh-mldsa44-ed25519$' "$WORK/server.conf"
grep -Ei '^authenticationmethods publickey$' "$WORK/server.conf"
grep -Ei '^passwordauthentication no$' "$WORK/server.conf"
grep -Ei '^permitrootlogin no$' "$WORK/server.conf"

UNIT=/lib/systemd/system/sshd-pq.service
if [ ! -f "$UNIT" ]; then
    UNIT=/usr/lib/systemd/system/sshd-pq.service
fi
test -f "$UNIT"
if command -v systemd-analyze >/dev/null 2>&1; then
    systemd-analyze verify "$UNIT"
fi

useradd --create-home --shell /bin/sh "$TEST_USER"
CREATED_USER=1
TEST_HOME=$(getent passwd "$TEST_USER" | cut -d: -f6)
/usr/bin/ssh-keygen-pq -q -t mldsa44-ed25519 -N '' \
    -f "$WORK/id_mldsa44_ed25519"
install -d -o "$TEST_USER" -g "$TEST_USER" -m 0700 "$TEST_HOME/.ssh"
install -o "$TEST_USER" -g "$TEST_USER" -m 0600 \
    "$WORK/id_mldsa44_ed25519.pub" "$TEST_HOME/.ssh/authorized_keys"

USE_SYSTEMD=0
if [ "$RUNNING_SYSTEMD" -eq 1 ] && [ "$TEST_PORT" = 3322 ] && \
    systemctl is-active --quiet sshd-pq; then
    USE_SYSTEMD=1
else
    /usr/sbin/sshd-pq -D -e -f /etc/ssh-pq/sshd_config \
        -o "Port=$TEST_PORT" -o "PidFile=$WORK/sshd.pid" \
        > "$WORK/sshd.log" 2>&1 &
    DAEMON_PID=$!
fi

: > "$WORK/scan"
attempt=0
while [ "$attempt" -lt 60 ]; do
    if [ -n "$DAEMON_PID" ] && ! kill -0 "$DAEMON_PID" 2>/dev/null; then
        cat "$WORK/sshd.log" >&2
        echo "sshd-pq exited before accepting connections." >&2
        exit 1
    fi
    if /usr/bin/ssh-keyscan-pq -T 2 -p "$TEST_PORT" \
        -t mldsa44-ed25519 127.0.0.1 > "$WORK/scan" 2>/dev/null && \
        [ -s "$WORK/scan" ]; then
        break
    fi
    attempt=$((attempt + 1))
    sleep 1
done
if ! grep -q 'ssh-mldsa44-ed25519 ' "$WORK/scan"; then
    if [ -f "$WORK/sshd.log" ]; then
        cat "$WORK/sshd.log" >&2
    fi
    echo "sshd-pq did not offer the expected host key." >&2
    exit 1
fi

run_client() {
    /usr/bin/ssh-pq -vv -p "$TEST_PORT" \
        -i "$WORK/id_mldsa44_ed25519" \
        -o IdentitiesOnly=yes \
        -o BatchMode=yes \
        -o ConnectTimeout=10 \
        -o StrictHostKeyChecking=no \
        -o "UserKnownHostsFile=$WORK/known_hosts" \
        "$TEST_USER@127.0.0.1" "$@"
}

if ! run_client "printf 'openssh-pq-ok\\n'" \
    > "$WORK/client.out" 2> "$WORK/client.log"; then
    cat "$WORK/client.log" >&2
    if [ -f "$WORK/sshd.log" ]; then
        cat "$WORK/sshd.log" >&2
    fi
    exit 1
fi

grep -Fx 'openssh-pq-ok' "$WORK/client.out"
grep -q 'kex: algorithm: mlkem768x25519-sha256' "$WORK/client.log"
grep -q 'kex: host key algorithm: ssh-mldsa44-ed25519' "$WORK/client.log"
grep -q 'Authenticated to .*using "publickey"' "$WORK/client.log"

# A classical-only KEX override must fail against the packaged server policy.
if /usr/bin/ssh-pq -vv -p "$TEST_PORT" \
    -i "$WORK/id_mldsa44_ed25519" \
    -o IdentitiesOnly=yes \
    -o BatchMode=yes \
    -o ConnectTimeout=10 \
    -o StrictHostKeyChecking=no \
    -o "UserKnownHostsFile=$WORK/known_hosts" \
    -o KexAlgorithms=curve25519-sha256 \
    "$TEST_USER@127.0.0.1" true \
    > "$WORK/classical.out" 2> "$WORK/classical.log"; then
    echo "A classical-only key exchange unexpectedly succeeded." >&2
    exit 1
fi
grep -q 'mlkem768x25519-sha256' "$WORK/classical.log"

if [ "$USE_SYSTEMD" -eq 1 ]; then
    systemctl is-active --quiet sshd-pq
fi

printf 'Integration test passed: hybrid ML-KEM KEX and ML-DSA public-key login.\n'
