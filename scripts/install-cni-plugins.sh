#!/usr/bin/env bash
set -euo pipefail

cni_version="${1:-v1.10.0}"
install_dir="${2:-/opt/cni/bin}"

if [ "$(id -u)" -ne 0 ]; then
  echo "error: run with sudo or as root when writing to ${install_dir}" >&2
  exit 1
fi

case "$(uname -m)" in
  x86_64)
    arch="amd64"
    ;;
  aarch64|arm64)
    arch="arm64"
    ;;
  *)
    echo "error: unsupported architecture $(uname -m)" >&2
    exit 1
    ;;
esac

tarball="cni-plugins-linux-${arch}-${cni_version}.tgz"
base_url="https://github.com/containernetworking/plugins/releases/download/${cni_version}"
work_dir="$(mktemp -d)"

cleanup() {
  rm -rf "${work_dir}"
}
trap cleanup EXIT

# download release archive and checksum
curl -fsSL -o "${work_dir}/${tarball}" "${base_url}/${tarball}"
curl -fsSL -o "${work_dir}/${tarball}.sha256" "${base_url}/${tarball}.sha256"

# verify integrity before extracting
cd "${work_dir}"
sha256sum -c "${tarball}.sha256"

# extract into target directory
mkdir -p "${install_dir}"
tar -C "${install_dir}" -xzf "${work_dir}/${tarball}"

# verify installed bridge plugin
"${install_dir}/bridge" 2>&1 || true
