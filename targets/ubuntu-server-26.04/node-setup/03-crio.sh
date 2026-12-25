#!/usr/bin/env bash
# Install CRI-O (the container runtime this cluster uses) and apply the custom
# runtime drop-in. Idempotent — safe to re-run.
#
# CRI-O is installed from the OpenSUSE repository (the official upstream source).
# Version is matched to the Kubernetes minor per CRI-O best practices.
#
# Expected versions:
#   cri-o matching the Kubernetes minor (exactly CRIO_VERSION when the site sets it), default runtime = crun,
#   cgroup_manager = systemd, socket unix:///var/run/crio/crio.sock, pause image = PAUSE_IMAGE

set -euo pipefail

# Repository channel (must equal the Kubernetes minor used by 04-kubetools.sh), for example v1.NN
CRIO_CHANNEL="${KUBE_MINOR:?KUBE_MINOR is required}"
PAUSE_IMAGE="${PAUSE_IMAGE:?PAUSE_IMAGE is required}"
# The pinned package version (for example 1.36.10), optional: empty installs the newest of the channel, which is not reproducible.
CRIO_VERSION="${CRIO_VERSION:-}"
# The pin is the upstream x.y.z (the package revision is matched by apt), and a pin outside the channel would never be found in it:
# refuse either before anything is installed, naming the keys.
if [[ -n "${CRIO_VERSION}" ]]; then
  [[ "${CRIO_VERSION}" =~ ^([0-9]+\.[0-9]+)\.[0-9]+$ ]] || { echo "  [FAIL] CRIO_VERSION must be x.y.z without a package revision, not ${CRIO_VERSION}" >&2; exit 1; }
  [[ "v${BASH_REMATCH[1]}" == "${CRIO_CHANNEL}" ]] || { echo "  [FAIL] CRIO_VERSION=${CRIO_VERSION} is not in the KUBE_MINOR=${CRIO_CHANNEL} stream" >&2; exit 1; }
fi

echo "==> 03-crio: installing CRI-O ${CRIO_VERSION:-${CRIO_CHANNEL} (newest)} + crun + conmon"

# ── Prerequisites for adding repositories ─────────────────────────────────────
if ! command -v curl &>/dev/null || ! command -v gpg &>/dev/null; then
  apt-get update -qq
  apt-get install -y -q curl gnupg
  echo "  [OK] curl and gnupg installed"
fi

# ── Add OpenSUSE CRI-O repository ─────────────────────────────────────────────
# The signing key belongs to the CRI-O project's openSUSE Build Service project (one key for all minors). It is downloaded on
# every run and accepted only if its fingerprint is pinned and it has not expired (see repokey.sh). Fingerprint cross-checked
# 2026-10-22 against public keyservers and a Kubernetes SIG repository that pins the same value; a rotation is adopted by adding
# the new fingerprint to CRIO_REPO_KEY_FPRS (site key).
# shellcheck source=repokey.sh
source "$(dirname "${BASH_SOURCE[0]}")/repokey.sh"
np_install_repo_key "CRI-O" "https://download.opensuse.org/repositories/isv:/cri-o:/stable:/${CRIO_CHANNEL}/deb/Release.key" \
  /etc/apt/keyrings/cri-o-apt-keyring.gpg "${CRIO_REPO_KEY_FPRS:-85B67D5C50100B1AC8CEFE49CBA9C85640A2B579}"

echo "deb [signed-by=/etc/apt/keyrings/cri-o-apt-keyring.gpg] \
https://download.opensuse.org/repositories/isv:/cri-o:/stable:/${CRIO_CHANNEL}/deb/ /" \
  | tee /etc/apt/sources.list.d/cri-o.list > /dev/null
echo "  [OK] CRI-O repository configured"

# ── Install from the OpenSUSE repository ──────────────────────────────────────
apt-get update -qq
if [[ -n "${CRIO_VERSION}" ]]; then
  # The pin must be published in the channel: say so, with what is there, rather than leave apt's message alone.
  # awk reads the whole list (no early exit under pipefail) and matches the version as text, followed by the package revision.
  if ! apt-cache madison cri-o | awk -v v="${CRIO_VERSION}-" 'index($3, v) == 1 {found = 1} END {exit !found}'; then
    echo "  [FAIL] cri-o ${CRIO_VERSION} is not in the ${CRIO_CHANNEL} repository; it has: $(apt-cache madison cri-o | awk '{print $3}' | tr '\n' ' ')" >&2
    exit 1
  fi
  apt-get install -y -q "cri-o=${CRIO_VERSION}-*" crun conmon
else
  echo "  [WARN] CRIO_VERSION is not set: installing the newest cri-o of ${CRIO_CHANNEL} (set it to make the install reproducible)"
  apt-get install -y -q cri-o crun conmon
fi
echo "  [OK] cri-o, crun, conmon installed"

# ── podman + skopeo for local-first image builds ──────────────────────────────
# podman builds first-party images directly into the SHARED containers/storage
# that CRI-O reads (see storage.conf below), so a locally-built image is usable by
# the kubelet with imagePullPolicy: IfNotPresent — no registry needed on the very
# first bootstrap. skopeo resolves published digests for the normal (pull) path.
apt-get install -y -q podman skopeo
echo "  [OK] podman, skopeo installed"

# Hold cri-o so it is upgraded deliberately (a new CRIO_VERSION and an unhold), alongside the Kubernetes minor version.
apt-mark hold cri-o
echo "  [OK] cri-o held (upgrade deliberately with the k8s minor)"

# ── Custom runtime drop-in ────────────────────────────────────────────────────
# The package ships /etc/crio/crio.conf.d/10-crio.conf (pause image, runtime
# paths under /usr/libexec/crio, crun as default). We add a second drop-in for
# the cluster-specific tuning captured from the live server. Drop-ins are merged
# in lexical order, so 10-runtime.conf refines 10-crio.conf.
mkdir -p /etc/crio/crio.conf.d
cat > /etc/crio/crio.conf.d/10-runtime.conf << EOF
[crio.image]
# Pin the pause image kubeadm uses, to suppress the inconsistency warning.
pause_image = "${PAUSE_IMAGE}"
# Cancel a pull that has received nothing for 60 s; kubelet then pulls again. CRI-O's default (0s) waits forever, and a
# CDN connection that goes silent mid-blob (seen on a cold node's first CNI pull) leaves the node NotReady.
pull_progress_timeout = "60s"

[crio.runtime]
default_runtime = "crun"
# cgroup_manager must match kubelet's cgroupDriver (both systemd).
cgroup_manager = "systemd"
# Raise the per-container PID limit for dense single-node workloads.
pids_limit = 4096
# Cap per-container log size at 50 MiB before rotation.
log_size_max = 52428800

[crio.runtime.runtimes.crun]
runtime_path = "/usr/bin/crun"
runtime_type = "oci"
runtime_root = "/run/crun"
EOF
echo "  [OK] /etc/crio/crio.conf.d/10-runtime.conf written"

# ── AppArmor profile for containers ───────────────────────────────────────────
# CRI-O's built-in `crio-default` profile lets a container's processes signal each other only when the peer's label is exactly
# `crio-default`. On Ubuntu 26.04 (AppArmor 5) crun and runc start a container with a stacked label (`crio-default//&crun`), so
# the rule never matches: a process cannot signal its own threads or children (Go's SIGURG preemption, `kill $child`, nginx
# workers; the kernel log fills with `operation="signal" ... peer="crio-default//&crun"` denials). `crio-stacked-default` is the
# same profile with those two peers (signal and ptrace) also matching a stacked label; CRI-O is told to use it, and to start only
# after AppArmor has loaded the profiles. Skipped on a host without AppArmor.
if [[ -d /sys/kernel/security/apparmor ]] && command -v apparmor_parser &>/dev/null; then
  install -m 0644 "$(dirname "${BASH_SOURCE[0]}")/crio-stacked-default.apparmor" /etc/apparmor.d/crio-stacked-default
  apparmor_parser -r /etc/apparmor.d/crio-stacked-default
  cat > /etc/crio/crio.conf.d/20-apparmor.conf << 'EOF'
[crio.runtime]
# /etc/apparmor.d/crio-stacked-default: the built-in crio-default refuses signals between a container's own processes on this OS.
apparmor_profile = "crio-stacked-default"
EOF
  mkdir -p /etc/systemd/system/crio.service.d
  cat > /etc/systemd/system/crio.service.d/10-apparmor.conf << 'EOF'
[Unit]
# CRI-O needs the AppArmor profile it names loaded before it starts a container.
After=apparmor.service
Wants=apparmor.service
EOF
  echo "  [OK] AppArmor profile crio-stacked-default loaded and set as CRI-O's default"
else
  echo "  [SKIP] AppArmor is not enabled on this host: CRI-O keeps its built-in profile"
fi

# ── Shared containers/storage (podman <-> CRI-O) ──────────────────────────────
# Pin the storage backend explicitly so rootful podman and CRI-O provably use the
# SAME graphroot. Both default to /var/lib/containers/storage, but making it
# explicit guarantees a `sudo podman build` image is visible to CRI-O regardless
# of package-default drift. Written before CRI-O starts so it takes effect on boot.
mkdir -p /etc/containers
cat > /etc/containers/storage.conf << 'EOF'
[storage]
driver = "overlay"
runroot = "/run/containers/storage"
graphroot = "/var/lib/containers/storage"

[storage.options]
# Let overlay pick the kernel-native driver; no fuse-overlayfs needed for rootful.
EOF
echo "  [OK] /etc/containers/storage.conf written (shared podman <-> CRI-O graphroot)"

# ── Start / enable CRI-O ──────────────────────────────────────────────────────
systemctl daemon-reload
systemctl enable --now crio

# Verify
if systemctl is-active --quiet crio; then
  echo "  [OK] crio is running"
  crio --version | head -1
else
  echo "  [FAIL] crio failed to start — check: journalctl -xeu crio"
  exit 1
fi

# Confirm the CRI socket is present (kubeadm criSocket points here).
if [[ -S /var/run/crio/crio.sock ]]; then
  echo "  [OK] CRI socket present at /var/run/crio/crio.sock"
else
  echo "  [WARN] /var/run/crio/crio.sock not found yet — it appears once crio is fully up"
fi

echo "==> 03-crio: done"
