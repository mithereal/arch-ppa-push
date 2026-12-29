#!/usr/bin/env bash
set -euo pipefail

VERSION="0.1.0"

usage() {
  cat << 'EOF'
arch-ppa-push - Build, GPG-sign, and upload Debian/Ubuntu source packages to Launchpad PPAs from Arch Linux

Usage:
  arch-ppa-push [options] <ppa:owner/ppa-name>

Options:
  -d, --dir <path>        Path to package repository containing debian/ (default: current directory)
  -k, --key <key-id>      GPG key ID, fingerprint, or email (default: extracted from debian/control Maintainer)
  -u, --ubuntu <release>  Ubuntu container tag to build in (default: 24.04)
  -n, --dry-run           Build and sign the source package locally without running dput
  -o, --out-dir <path>    Keep built .dsc/.changes artifacts in <path> (implied by --dry-run)
  -h, --help              Show this help message
  -v, --version           Show version

Examples:
  arch-ppa-push ppa:myuser/my-ppa
  arch-ppa-push -k 0123456789ABCDEF -d ./my-debian-repo ppa:myuser/my-ppa
  arch-ppa-push --dry-run -o ./dist ppa:myuser/my-ppa
EOF
}

REPO_DIR="$(pwd)"
PPA_TARGET=""
GPG_KEY=""
UBUNTU_TAG="24.04"
DRY_RUN=0
OUT_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--dir)
      REPO_DIR="$(cd "$2" && pwd)"
      shift 2
      ;;
    -k|--key)
      GPG_KEY="$2"
      shift 2
      ;;
    -u|--ubuntu)
      UBUNTU_TAG="$2"
      shift 2
      ;;
    -n|--dry-run)
      DRY_RUN=1
      shift
      ;;
    -o|--out-dir)
      OUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -v|--version)
      echo "arch-ppa-push ${VERSION}"
      exit 0
      ;;
    ppa:*)
      PPA_TARGET="$1"
      shift
      ;;
    *)
      echo "Error: Unknown argument '$1'" >&2
      usage
      exit 1
      ;;
  esac
done

if [[ -z "$PPA_TARGET" ]]; then
  echo "Error: Target PPA is required (e.g. ppa:username/ppa-name)." >&2
  usage
  exit 1
fi

for cmd in podman gpg tar; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: Required command '$cmd' is not installed." >&2
    exit 1
  fi
done

if [[ ! -f "${REPO_DIR}/debian/control" || ! -f "${REPO_DIR}/debian/changelog" ]]; then
  echo "Error: '${REPO_DIR}/debian/control' and 'debian/changelog' are required." >&2
  exit 1
fi

PKG="$(awk '/^Source:/{print $2; exit}' "${REPO_DIR}/debian/control")"
VER="$(head -n 1 "${REPO_DIR}/debian/changelog" | sed -E 's/^[^(]+\(([^)]+)\).*/\1/')"
UPSTREAM_VER="${VER%-*}"

if [[ -z "$PKG" || -z "$VER" ]]; then
  echo "Error: Could not parse package name or version from debian/control and debian/changelog." >&2
  exit 1
fi

if [[ -z "$GPG_KEY" ]]; then
  GPG_KEY="$(sed -n 's/^Maintainer:.*<\([^>]*\)>.*/\1/p' "${REPO_DIR}/debian/control" | head -n 1)"
fi

if [[ -z "$GPG_KEY" ]]; then
  echo "Error: Could not determine GPG signing key. Pass -k <key-id-or-email>." >&2
  exit 1
fi

if ! gpg --list-secret-keys "$GPG_KEY" >/dev/null 2>&1; then
  echo "Error: No local secret GPG key found matching '${GPG_KEY}'." >&2
  echo "Run 'gpg --list-secret-keys --keyid-format=long' to see available keys." >&2
  exit 1
fi

STAGE="$(mktemp -d /tmp/arch-ppa-push.XXXXXX)"
cleanup() {
  rm -rf "$STAGE"
}
trap cleanup EXIT

SRC_TREE="${STAGE}/${PKG}-${UPSTREAM_VER}"
mkdir -p "$SRC_TREE"

echo "==> Staging source tree for ${PKG} (${VER})..."
tar -C "$REPO_DIR" \
  --exclude='.git' \
  --exclude='*.deb' \
  --exclude='*.dsc' \
  --exclude='*.changes' \
  --exclude='*.buildinfo' \
  --exclude='*.tar.*' \
  -cf - . | tar -C "$SRC_TREE" -xf -

echo "==> Exporting GPG signing key (${GPG_KEY}) into ephemeral keyring..."
gpg --export-secret-keys --armor "$GPG_KEY" > "${STAGE}/sec.asc"
gpg --export --armor "$GPG_KEY" > "${STAGE}/pub.asc"
chmod 600 "${STAGE}/sec.asc"

DPUT_CMD="dput '${PPA_TARGET}' '${PKG}_${VER}_source.changes'"
if (( DRY_RUN == 1 )); then
  DPUT_CMD="echo '==> Dry run enabled: skipping dput upload.'"
fi

echo "==> Building and signing source package inside Ubuntu ${UBUNTU_TAG} container..."
podman run --rm \
  -v "${STAGE}:/build:Z" \
  -w "/build/${PKG}-${UPSTREAM_VER}" \
  "docker.io/library/ubuntu:${UBUNTU_TAG}" \
  bash -c "
    set -euo pipefail
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq debhelper dpkg-dev devscripts dput ca-certificates >/dev/null
    export GNUPGHOME=/tmp/gnupg-ppa
    mkdir -p \"\$GNUPGHOME\" && chmod 700 \"\$GNUPGHOME\"
    gpg --batch --import /build/pub.asc /build/sec.asc >/dev/null 2>&1
    dpkg-buildpackage -S -us -uc
    cd /build
    debsign -k '${GPG_KEY}' '${PKG}_${VER}_source.changes'
    ${DPUT_CMD}
  "

if [[ -n "$OUT_DIR" ]]; then
  mkdir -p "$OUT_DIR"
  cp -f "${STAGE}/${PKG}_${VER}"* "$OUT_DIR/"
  echo "==> Saved build artifacts to ${OUT_DIR}/"
elif (( DRY_RUN == 1 )); then
  mkdir -p "${REPO_DIR}/dist"
  cp -f "${STAGE}/${PKG}_${VER}"* "${REPO_DIR}/dist/"
  echo "==> Saved dry-run build artifacts to ${REPO_DIR}/dist/"
fi

if (( DRY_RUN == 0 )); then
  echo "==> Upload complete! Launchpad will build ${PKG} (${VER}) and notify you via email."
fi
