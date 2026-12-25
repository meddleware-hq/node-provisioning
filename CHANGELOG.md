# Changelog

All notable changes to this project are documented here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.0.12] - 2026-12-25

### Fixed

- `03-crio.sh` sets CRI-O's `pull_progress_timeout` to 60 s (CRI-O's default, 0, never times out). In a VM rehearsal of a fresh node, both CDN connections of the
  Cilium agent's image went silent at 86 MB and 119 MB, and the pull hung for over seven minutes with the node `NotReady`; with the timeout the pull is cancelled and
  retried, and the retry took 28 s. Tested in `tests/crio-runtime.test.sh`; described in `docs/node-setup.md`.

## [0.0.11] - 2026-12-24

### Added

- `CRIO_VERSION` (optional site setting, recommended): the exact cri-o release, `x.y.z` in the `KUBE_MINOR` stream. `03-crio.sh` installs exactly it and holds it,
  refuses a value outside the stream or with a package revision before anything is installed, and refuses one the repository does not publish, listing what it does.
  Without it the newest cri-o of the stream is installed, as before, with a warning: two builds a week apart could run different runtimes. Tested in
  `tests/crio-version.test.sh`.

### Fixed

- Three checks piped a command into `grep -q` under `pipefail`, where grep's early exit can fail the pipeline although the text matched: `02-kernel.sh` could
  miss active swap, `05-ufw.sh` could stop with "SSH is not allowed" on a correct ruleset, and `08-hardening.sh` could take an unredacted password line in the
  installer's copy for a redacted one and leave it. Each now reads its input through a process substitution; the VM harness's checks likewise. Found by
  shellcheck's SC2337; the remaining warnings of the newer shellcheck (SC2115, SC2336) are fixed in the tests too.

## [0.0.10] - 2026-12-19

### Changed

- Published from the GitHub organisation `meddleware-hq`: the repository moved, so the release signature, provenance and registry namespace follow. No code change.

## [0.0.9] - 2026-12-19

### Fixed

- Containers could not signal their own processes on Ubuntu 26.04: crun and runc start a container with the stacked AppArmor label `crio-default//&crun`, which CRI-O's built-in profile
  does not match, so a Go program's SIGURG preemption and a plain `kill $child` were denied (thousands of `operation="signal"` denials in the kernel log). `03-crio.sh` now installs the profile
  `crio-stacked-default` (the built-in one with the signal and ptrace peers also matching a stacked label), sets it as CRI-O's `apparmor_profile` and orders CRI-O after `apparmor.service`.
  A host without AppArmor skips the step. Tested in `tests/crio-apparmor.test.sh`; proven on a running node (a pod's `kill` of its child succeeds, mounts and `/proc/sys` writes stay denied).

## [0.0.8] - 2026-12-18

### Added

- `RADICLE_PORT` (optional site setting, an integer from 1024 to 65535, unset by default): `05-ufw.sh` opens that one TCP port from anywhere, for a service
  reached through a router port forward (a Radicle seed uses 8776). Unset opens nothing; an invalid value stops the script before the firewall changes.

## [0.0.7] - 2026-12-10

### Changed

- `KUBE_MINOR` has its own schema type, `minor` (`v` and two numbers, for example `v1.36`). It was free text, and it is written into the Kubernetes and CRI-O
  package repository addresses and an apt source line, where a `/` or a space would change what is fetched. An existing site with a valid channel is unaffected.

### Documentation

- `docs/configuration.md` lists every environment variable the tool reads (it named only `INSTANCE_ID` and the Pro token).
- Twenty comment lines that began `# #` (a wrapped line that had gained a second marker) and three duplicated comment blocks in `lib/config.sh` are cleaned up; no code changed.

## [0.0.6] - 2026-12-06

### Changed

- The firewall no longer opens ports 10257 (kube-controller-manager) and 10259 (kube-scheduler) to the LAN: both listen on loopback only, so nothing needs them. 10250 (kubelet) and 6443 stay.

## [0.0.5] - 2026-12-04

### Added

- `SSH_ALLOW_TCP_FORWARDING=loopback` (the key is now `false`, `loopback` or `true`; `false` stays the default): `08-hardening.sh` writes `AllowTcpForwarding local` and `PermitOpen 127.0.0.1:* [::1]:*`, so `ssh -L` works only to the node's own loopback (what carrying a `kubectl port-forward` to an admin UI needs) and never `-R`. Three new checks in `tests/hardening.test.sh` (the lines written, not `yes`, and back to `no` removes `PermitOpen`); the rollback check now starts from a configuration that differs from the one it asks for.

## [0.0.4] - 2026-11-27

### Fixed

- A refused free-text value (`text`, `path`, `list:text`) is named by its key and type only, never repeated, because it can be an address with a user name and
  password (`PAUSE_IMAGE`, for example). Shipped in this release; this entry was missing when it was written and was added on 2026-12-10.

### Documentation

- Documentation pass (workspace documentation standard): every file has a header and line-level comments, and every function a comment above it.
  `CONTRIBUTING.md` is new. The example site's YAML fragments are commented, so the golden renders in `tests/golden/` gain those comment lines and
  a new content-derived instance id; no value changed. Two stale statements were corrected: `tests/run-order.test.sh` said 05 was a reported failure
  (it is fatal, like 00-04 and 08), and the VM harness's header listed `scrub` among the default scenarios (it is not).
- `tests/ufw.test.sh`: an unused placeholder scenario (it checked nothing, and a `sed` deleted it from the driver before it ran) is removed.

## [0.0.3] - 2026-11-12

### Fixed

- `06-telemetry.sh` no longer claims to disable snap metrics: `snap set system metrics.enabled=false` set a key that does not exist
  (the error was hidden), so it did nothing. snapd has no such switch; the block now says so.

## [0.0.2] - 2026-10-23

### Fixed

- `01-preflight.sh` reported "data disk already provisioned" when the label `persistent` existed on **any** disk (for example the
  old install's disk). It now looks only at partitions of the configured data disk and warns about the label on any other disk.

### Documentation

- `docs/configuration.md`: the installer network must match the switch. When the node's ports are an LACP aggregate, a single
  NIC in the installer gets carrier and an address but no traffic until LACP negotiates; describe the same bond (and VLAN) in
  `installer-network.yaml` that the installed system uses.

## [0.0.1] - 2026-10-23

First version, extracted from the platform workspace's in-tree OS tooling.

### Added

- `bin/node-provisioning` with `render`, `validate`, `build-seed`, `node-setup`, `check-hygiene` and `version`.
- Autoinstall seed rendering from a private **site** (strict, schema-typed `KEY=value` files plus two site-owned network
  fragments), validated against the pinned Subiquity 26.04.1 autoinstall schema, `cloud-init schema` and `netplan generate`;
  images in three formats (ISO, 4 MiB VFAT, 1.44 MB FAT12 for a BMC virtual floppy).
- Node-setup scripts 00–08 and a runner (`run.sh`) with fixed order and failure semantics; new `08-hardening.sh`.
- Public-hygiene scan (`scripts/check-public-hygiene.sh`) with a site-derived denylist, a history scanner (`scripts/scan-history.sh`) and a pre-commit hook; release workflow (deterministic
  `git archive` tarball, keyless cosign bundle, GitHub attestation, GitHub Release and OCI publish); a manual QEMU/KVM VM test
  matrix (`tests/vm/`: probe, install, setup, scrub, negative, reinstall), run against Ubuntu Server 26.04.1.

### Security

- `03-crio.sh` and `04-kubetools.sh` install the repository signing keys through `repokey.sh`: a fresh download on every run, accepted only if
  every primary key has a pinned fingerprint and none is expired or revoked (override: `CRIO_REPO_KEY_FPRS`, `KUBE_REPO_KEY_FPRS`).
- `WIPE_DATA_DISK` is `0`, `1` or `force`; `1` never erases a layout the script created. `check-public-hygiene.sh` trims denylist terms and reports how many it loaded.

- Disks are selected by udev `ID_SERIAL` with no default; the installer aborts before touching storage unless exactly one disk
  carries the OS serial and exactly one the data serial.
- The data-disk script works only on the named disk, ignores labels on other devices, mounts by UUID and refuses unrecognised
  partitions unless explicitly told otherwise.
- Multi-line installer commands fail closed; a firewall failure still enables the firewall with SSH allowed; an invalid sshd
  configuration is rolled back before activation.
- Secrets are read from 0600 files or the environment, never printed, passed in argv or written to tracked files; seeds are mode 0600.
- Images are byte-reproducible for the same inputs.
- Administrator names the installer refuses (`admin`, `root`, `operator`, ...) are rejected when the seed is rendered (built-in list always; the installer's own pinned list when fetched).
- `08-hardening.sh` redacts the password hash and any token in the installer's root-only copy of the seed's user-data.

### Changed (relative to the in-tree tooling it replaces)

- No swap partition and `swap: size: 0`; explicit timezone; `apt.fallback` is a site key; the Ubuntu Pro token appears once.
- Preflight checks the OS and data disks by serial; the telemetry hosts block is merged entry by entry.
- The `ntp:` block of the old cloud-init reference was not carried over (Ubuntu 25.10+ uses chrony with NTS).
