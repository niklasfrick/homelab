#!/usr/bin/env bash
# Install the pinned k3s server on k3s-ste-1.
# Run ON THE NODE as root, from a copy of clusters/k3s-ste-1/, after
# scripts/bootstrap-host.sh:
#   sudo ./scripts/install-k3s.sh
# Reads the version from k3s/k3s-version.yaml and the config from
# k3s/config.yaml. Checks the host prerequisites first and stops if one fails.
# The prerequisite checks are eval-ed later, so single quotes are intended.
# shellcheck disable=SC2016
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
version="$(awk '/^k3sVersion:/ {print $2}' "$here/k3s/k3s-version.yaml")"
[ -n "$version" ] || { echo "no k3sVersion in k3s/k3s-version.yaml" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)" >&2; exit 1; }

fail=0
check() { if eval "$2" >/dev/null 2>&1; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
check "cgroup v2 mounted"             '[ "$(stat -fc %T /sys/fs/cgroup)" = cgroup2fs ]'
check "memory cgroup controller"      'grep -qw memory /sys/fs/cgroup/cgroup.controllers'
check "swap off"                      '[ "$(swapon --noheadings | wc -l)" -eq 0 ]'
check "lan0 present (netplan rename)" 'ip link show lan0'
check "networkd leaves Cilium routes" '[ -f /etc/systemd/networkd.conf.d/90-cilium.conf ]'
check "nfs-common installed"          'command -v mount.nfs'
check "vxlan module"                  'modinfo vxlan'
check "wireguard module"              'modinfo wireguard'
[ "$fail" -eq 0 ] || { echo "prerequisites failed, not installing" >&2; exit 1; }

install -d -m 0755 /etc/rancher/k3s
install -m 0600 "$here/k3s/config.yaml" /etc/rancher/k3s/config.yaml

echo "installing k3s $version"
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$version" INSTALL_K3S_EXEC="server" sh -

echo
echo "k3s installed. The node stays NotReady until Cilium is installed (README step 2)."
k3s kubectl get nodes -o wide || true
