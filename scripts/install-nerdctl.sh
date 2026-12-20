#!/usr/bin/env bash

VERSION="${VERSION:-2.4.3}"
ARCH="${ARCH:-$(dpkg --print-architecture)}"
OS="${OS:-linux}"
INSTALL_DIR="${INSTALL_DIR:-/usr/local/bin}"
DOWNLOAD_DIR="${DOWNLOAD_DIR:-/tmp}"
REPO="${REPO:-https://github.com/containerd/nerdctl}"

ARCHIVE="nerdctl-${VERSION}-${OS}-${ARCH}.tar.gz"
URL="${REPO}/releases/download/v${VERSION}/${ARCHIVE}"

curl -fSL "$URL" -o "${DOWNLOAD_DIR}/${ARCHIVE}"

sudo tar -xzf "${DOWNLOAD_DIR}/${ARCHIVE}" -C "$INSTALL_DIR" nerdctl

rm "${DOWNLOAD_DIR}/${ARCHIVE}"
