# openssh-pq

*The package deliberately does not conflict with or replace the native `openssh-server`*

An OpenSSH server and client package with hybrid post-quantum cryptography enforced by default, ML-KEM/ML-DSA which
are lattice-based crypto.

Key Exchange: `mlkem768x25519-sha256`
Auth: `ssh-mldsa44-ed25519`

ML-KEM and ML-DSA are standardized by NIST: FIPS 203 and FIPS 204.

Uses the default TCP port 3322 so you can run it alongside your distro's openssh and test to make sure everything
works and you still have access before trying to rely on it.

It packages **OpenSSH 10.6p2** without modifying upstream source, since it already supports the above algos.


## APT Install

Currently supports:
- Ubuntu 24.04
- Ubuntu 26.04
- Raspbian Trixie (13)

Install the public key:

```bash
sudo install -d -m 0755 /etc/apt/keyrings
sudo curl -fsSL \
  https://johannestaas.github.io/openssh-pq/openssh-pq-archive-keyring.gpg \
  -o /etc/apt/keyrings/openssh-pq.gpg
sudo chmod 644 /etc/apt/keyrings/openssh-pq.gpg
```

Verify it:

```bash
gpg --show-keys --fingerprint /etc/apt/keyrings/openssh-pq.gpg
```

The expected signing key fingerprint is:

```text
FF662C147934C0D273ADCFE594F9A3D3672E9FA8
```

Add it to your sources

```bash
sudo tee /etc/apt/sources.list.d/openssh-pq.sources >/dev/null <<EOF
Types: deb
URIs: https://johannestaas.github.io/openssh-pq/
Suites: $(. /etc/os-release && echo "$VERSION_CODENAME")
Components: main
Signed-By: /etc/apt/keyrings/openssh-pq.gpg
EOF
```

Use apt!

```bash
sudo apt update
sudo apt install openssh-pq
```

## Paths/Names

`/etc/ssh-pq/`
`/etc/pam.d/sshd-pq`
`/opt/openssh-pq/`

Service: `sshd-pq.service`

All public commands are explicitly suffixed with `-pq` so they don't conflict, eg: `ssh-pq`, `ssh-keygen-pq`


## Packaged for Ubuntu 24.04, 26.04, and Raspbian Trixie

GitHub Actions builds and tests these packages:

| Target system | Architecture | Debian version | GitHub asset filename |
| --- | --- | --- | --- |
| Ubuntu 24.04 LTS (Noble) | `amd64` | `10.6p2-1~ubuntu24.04` | `10.6p2-1.ubuntu24.04` |
| Ubuntu 26.04 LTS (Resolute) | `amd64` | `10.6p2-1~ubuntu26.04` | `10.6p2-1.ubuntu26.04` |
| Raspberry Pi OS / Debian 13 (Trixie), 64-bit | `arm64` | `10.6p2-1~deb13` | `10.6p2-1.deb13` |

It might eventually work with 32-bit armhf but still testing. The `armhf` build would target ARMv7 or newer.

| Target system | Architecture | Debian version | GitHub asset filename |
| --- | --- | --- | --- |
| Raspberry Pi OS / Debian 13 (Trixie), 32-bit | `armhf` | `10.6p2-1~deb13` | `10.6p2-1.deb13` |

The ARM packages are built in clean Debian 13 target containers and are suitable for Raspberry Pi OS Trixie.

ARMv6-only Pi 1 and the original Pi Zero hardware require a separate Raspbian ARMv6 build.

Check the running userspace architecture with:

```bash
dpkg --print-architecture
```


## Manual Install

For the initial release, these commands select the package matching your distro codename and architecture:

```bash
RELEASE=10.6p2-1

. /etc/os-release

case "${VERSION_CODENAME:-}" in
  noble)
    PACKAGE_VERSION="${RELEASE}~ubuntu24.04"
    DOWNLOAD_VERSION="${RELEASE}.ubuntu24.04"
    ;;
  resolute)
    PACKAGE_VERSION="${RELEASE}~ubuntu26.04"
    DOWNLOAD_VERSION="${RELEASE}.ubuntu26.04"
    ;;
  trixie)
    PACKAGE_VERSION="${RELEASE}~deb13"
    DOWNLOAD_VERSION="${RELEASE}.deb13"
    ;;
  *) echo "Unsupported distribution: ${PRETTY_NAME:-unknown}" >&2; exit 1 ;;
esac

ARCH=$(dpkg --print-architecture)
BASE="https://github.com/johannestaas/openssh-pq/releases/download/v$RELEASE"
PACKAGE="openssh-pq_${DOWNLOAD_VERSION}_${ARCH}.deb"

curl -fLO "$BASE/$PACKAGE"
curl -fLO "$BASE/SHA256SUMS"

sha256sum -c --ignore-missing SHA256SUMS
test "$(dpkg-deb --field "$PACKAGE" Version)" = "$PACKAGE_VERSION"
sudo apt install "./$PACKAGE"
```
Installation creates the dedicated `sshd-pq` privilege-separation account, generates a unique hybrid host key if one
does not exist, validates the server configuration, and enables and starts `sshd-pq.service`.


## Server Management

Manage the service with:

```bash
systemctl status sshd-pq
sudo systemctl restart sshd-pq
journalctl -u sshd-pq
sudo /usr/sbin/sshd-pq -t -f /etc/ssh-pq/sshd_config
```

The server accepts public-key authentication only.

Password, keyboard-interactive, hostbased, empty-password, and direct root login authentication are disabled.
GSSAPI support is not compiled in. PAM remains enabled for account and session policy.


## Client Management

Install the package on the client as well, then generate a hybrid user key.

Run keygen and use a strong passphrase:

```bash
ssh-keygen-pq -t mldsa44-ed25519 -f ~/.ssh/id_mldsa44_ed25519
```

Then install the public key on the server in `~/.ssh/authorized_keys` like any other ssh server.

```bash
cat ~/.ssh/id_mldsa44_ed25519.pub

# copy that into a remote server's ~/.ssh/authorized_keys
```

Then connect through the packaged client:

```bash
ssh-pq USER@SERVER
```

The `ssh-pq` default configuration selects port 3322 and the required PQ algorithms.

You can still make the port explicit if desired:

```bash
ssh-pq -p 3322 USER@SERVER
```

To inspect the negotiated algorithms during a test connection:

```bash
ssh-pq -vv USER@SERVER true 2>&1 | grep -E 'kex: algorithm|kex: host key'
```

Expected output includes:

```
kex: algorithm: mlkem768x25519-sha256
kex: host key algorithm: ssh-mldsa44-ed25519
```


## PQ Suffix Commands

Use these public entry points to avoid accidentally invoking the native tools:

| Command | Purpose |
| --- | --- |
| `ssh-pq` | PQ-only SSH client |
| `scp-pq` | Secure copy using the PQ client |
| `sftp-pq` | SFTP client |
| `ssh-keygen-pq` | Generate and inspect hybrid keys |
| `ssh-keyscan-pq` | Retrieve hybrid host public keys |
| `ssh-add-pq`, `ssh-agent-pq` | Manage PQ keys in an agent |
| `sshd-pq` | Server binary, normally managed by systemd |

These commands link to the isolated installation under `/opt/openssh-pq`.


## Build locally

Install the prerequisites:

```bash
sudo apt update
sudo apt install \
  build-essential \
  debhelper \
  devscripts \
  fakeroot \
  pkg-config \
  libssl-dev \
  libpam0g-dev \
  zlib1g-dev \
  libfido2-dev \
  libcbor-dev \
  libcrypt-dev \
  curl \
  ca-certificates \
  gnupg
```

Build a package with the same target-specific version. For example:

```bash
TARGET_SUFFIX=ubuntu24.04 TARGET_DISTRIBUTION=noble ./scripts/build.sh

# or
TARGET_SUFFIX=ubuntu26.04 TARGET_DISTRIBUTION=resolute ./scripts/build.sh

# or
TARGET_SUFFIX=deb13 TARGET_DISTRIBUTION=trixie ./scripts/build.sh
```

The variables affect only the copied build tree.

The resulting `.deb`, `.buildinfo`, and `.changes` files are written to `artifacts/`.

Install the compiled package with:

```bash
sudo apt install ./artifacts/openssh-pq_*_$(dpkg --print-architecture).deb
```

`scripts/fetch.sh` downloads the upstream tarball only when it is not cached.

Every invocation verifies both a pinned SHA-256 digest and the upstream PGP signature from Damien Miller's pinned
OpenSSH release-signing key.


## Releases

The build workflow runs for Ubuntu 24.04 and 26.04 on `amd64`, plus Trixie on `arm64` and `armhf`.

A signed version tag matching the base Debian package version triggers the same builds followed by a GitHub release:

```bash
git tag -s v10.6p2-1
git push origin v10.6p2-1
```

The release contains the four target packages and `SHA256SUMS`.

## notes

- Only `ssh-mldsa44-ed25519` host and user signatures are enabled.
- Keep the native SSH service available during initial testing and verify recovery access before exposing the service.
- Purging the package removes its generated host key and privilege-separation account. Removing without purging
  preserves host identity and configuration.


## License

The packaging is BSD-2-Clause licensed. OpenSSH retains its upstream BSD/ISC/MIT-style licenses.

Binary packages include the complete upstream notices as `/usr/share/doc/openssh-pq/LICENCE.OpenSSH`.
