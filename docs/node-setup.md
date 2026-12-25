# Node setup

`node-provisioning node-setup` runs the numbered scripts of a target in a fixed order, as root, on the node. Every script
is idempotent.

| Step | Script | Failure |
| --- | --- | --- |
| preflight | `01-preflight.sh` | fatal (skip with `SKIP_PREFLIGHT=1`) |
| base packages | (runner) | fatal |
| data disk | `00-data-disk.sh` | fatal |
| kernel | `02-kernel.sh` | fatal |
| container runtime | `03-crio.sh` | fatal |
| kubernetes tools | `04-kubetools.sh` | fatal |
| firewall | `05-ufw.sh` | fatal (a failure still enables the firewall with SSH allowed) |
| telemetry opt-outs | `06-telemetry.sh` | reported, continues |
| Ubuntu Pro posture | `07-ubuntu-pro.sh` | reported, continues |
| host hardening | `08-hardening.sh` | fatal |

Configuration arrives as environment variables: run with `--site DIR --node NAME` to export the site and node values, or
export them yourself. Required: `KUBE_MINOR`, `KUBE_VERSION`, `PAUSE_IMAGE`, `LAN_CIDR`, `POD_CIDR`. Recommended: `CRIO_VERSION`, the exact
cri-o release (`x.y.z` in the `KUBE_MINOR` stream; `03-crio.sh` refuses one outside the stream or absent from the repository, and without
it installs the newest of the stream, so two builds can differ). Other knobs are listed in `run.sh`.

## Data disk (00)

Works only on the disk whose udev `ID_SERIAL` equals `DATA_DISK_SERIAL` (required; exactly one disk must match; the root
disk is refused). Device names and "the largest disk" are never used.

It creates three labelled ext4 partitions once (`etcd`, `longhorn-nvme`, `persistent`), then on later runs recognises the
layout **on that disk** and re-mounts it. The labels and mount points (`/var/lib/etcd`, `/var/lib/longhorn-nvme`,
`/var/lib/persistent`) are a stable contract; `/etc/fstab` entries use the partitions' UUIDs. The installer never touches
the data disk, so reinstalling the OS keeps its data.

- The same labels on **another** device (a disk from an earlier install) are reported as a warning and ignored; they can
  neither be mistaken for this layout nor mounted.
- If the selected disk holds partitions that are not this layout, the script refuses unless `WIPE_DATA_DISK=1`. That
  override only ever applies to the disk named by the serial, and it only erases **unrecognised** data: a layout this script
  created is kept, so re-running a failed first run with the flag still set is safe. `WIPE_DATA_DISK=force` rebuilds even
  that layout (destroying its data). Any other value is rejected.
- If `/etc/fstab` already maps one of the mount points to a different source, the script stops rather than change it.

## Firewall (05)

`LAN_CIDR` and `POD_CIDR` are required. Administrative ports are restricted to `LAN_CIDR`; SSH stays open from anywhere
(key-only). `ALLOW_ANYWHERE=1` opens everything and is only for an isolated bench network.

`RADICLE_PORT` (optional, unset by default) opens one TCP port from anywhere, for a service the operator deliberately exposes through
a router port forward; a Radicle seed uses 8776. It must be a single port from 1024 to 65535, and an invalid value stops the script before
the firewall is touched. Unset or empty opens nothing.

## The AppArmor profile of containers (03)

On Ubuntu 26.04 (AppArmor 5) crun and runc start a container with a stacked label (`crio-default//&crun`). CRI-O's built-in `crio-default`
profile lets a container's processes signal each other only when the peer's label is exactly `crio-default`, so inside a container a process
could not signal its own threads or children: Go programs lost goroutine preemption (SIGURG), `kill $child` failed with "Permission denied",
and the kernel log filled with `operation="signal"` denials. `03-crio.sh` installs `crio-stacked-default` (`crio-stacked-default.apparmor`),
the same profile with the signal and ptrace peers also matching a stacked label, loads it, sets it as CRI-O's `apparmor_profile`
(`/etc/crio/crio.conf.d/20-apparmor.conf`) and orders CRI-O after `apparmor.service` (`/etc/systemd/system/crio.service.d/10-apparmor.conf`).
Every protection of the built-in profile stays (no mounts, no writes under `/proc` and `/sys`, no kernel security directory). New containers get
the profile; running ones keep theirs until they are recreated. A host without AppArmor skips the step. Check: a pod's
`/proc/self/attr/current` reads `crio-stacked-default//&crun (mixed)` and `sh -c 'sleep 30 & kill $!'` succeeds.

## A stalled image pull (03)

CRI-O's default `pull_progress_timeout` is `0s`: no timeout. If a registry or CDN connection goes silent partway through a blob, the
pull waits forever and the pod stays in `ContainerCreating` or `Init`; on a fresh node that is the CNI agent, so the node stays
`NotReady`. `03-crio.sh` sets `pull_progress_timeout = "60s"` in `/etc/crio/crio.conf.d/10-runtime.conf`: a pull that receives nothing
for 60 s is cancelled and kubelet pulls again with its usual back-off. A slow link that keeps delivering data is not affected. Check:
`sudo crio config 2>/dev/null | grep '^pull_progress_timeout'` prints `1m0s`.

## Package repository keys (03, 04)

The CRI-O and Kubernetes apt keys are downloaded on every run and installed only if every primary key in the download has a
pinned fingerprint, none is expired or revoked, and the file is an OpenPGP public key (`repokey.sh`). The keyring is replaced
only when it changed, so an upstream extension of the same key is adopted automatically and a repeat run reports "unchanged".
A warning appears when a key has fewer than 60 days left.

The fingerprints are public values pinned in the scripts. If a vendor switches to a **new** key, the run fails closed until the
new fingerprint has been verified from an independent source (a public keyserver, the vendor's documentation, a second
project that pins it) and added to the site: `KUBE_REPO_KEY_FPRS` / `CRIO_REPO_KEY_FPRS` (comma-separated; list the old and the
new one during a rotation).
