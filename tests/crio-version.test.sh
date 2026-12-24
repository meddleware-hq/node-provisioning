#!/usr/bin/env bash
# CRIO_VERSION, the exact cri-o release (03-crio.sh): a value outside the KUBE_MINOR stream or with a package revision is refused before
# anything is installed; a pin is checked against the repository and installed exactly; no pin keeps the old behaviour with a warning.
# The refusals run the real script (they come before its first side effect); the install path is checked in the script's text.
source "$(dirname "$0")/lib.sh"
S="${ROOT}/targets/ubuntu-server-26.04/node-setup/03-crio.sh"

# crio <CRIO_VERSION>: run 03-crio.sh with the v1.36 stream and a pin, output in $OUT, status in $RC. Only refusals may be run this way.
crio() { OUT="$(env KUBE_MINOR=v1.36 PAUSE_IMAGE=registry.k8s.io/pause:3.10.2 CRIO_VERSION="$1" bash "${S}" 2>&1)"; RC=$?; }
# refused <name> <text>: the last run stopped with status 1, said <text> and did not reach the first step that changes the host.
refused() {
  if [[ "${RC}" -eq 1 && "${OUT}" == *"$2"* && "${OUT}" != *"==> 03-crio"* ]]; then ok "$1"; else bad "$1 (status ${RC}: ${OUT})"; fi
}

crio 1.37.5;      refused "a pin from another stream is refused before anything happens" "is not in the KUBE_MINOR=v1.36 stream"
crio 1.36.10-1.1; refused "a pin with a package revision is refused" "without a package revision"
crio 1.36;        refused "a pin without the patch number is refused" "must be x.y.z"
crio '1.36.1*';   refused "a pattern is refused" "must be x.y.z"

# The install path, in the script's order: the pin is looked up in the repository, then installed exactly, then held.
check "the pin is looked up in the repository" grep -qF "apt-cache madison cri-o | awk -v v=\"\${CRIO_VERSION}-\"" "${S}"
check "the pin is installed exactly" grep -qF '"cri-o=${CRIO_VERSION}-*"' "${S}"
# line <text>: the number of the first line of 03-crio.sh that contains the text, to compare the order of two steps.
line() { grep -nF -- "$1" "${S}" | head -1 | cut -d: -f1; }
check "the lookup comes before the install" test "$(line 'apt-cache madison cri-o | awk -v')" -lt "$(line '"cri-o=${CRIO_VERSION}-*"')"
check "cri-o is held after the install" test "$(line '"cri-o=${CRIO_VERSION}-*"')" -lt "$(line 'apt-mark hold cri-o')"
check "no pin warns that the install is not reproducible" grep -qF "CRIO_VERSION is not set: installing the newest" "${S}"
check "the repository channel is KUBE_MINOR, not the pin" bash -c "grep -F 'cri-o:/stable:/' '${S}' | grep -vq 'CRIO_VERSION'"

# The lookup itself, on a madison listing of the kind apt prints: the pinned version followed by a revision matches, a longer one does not.
MADISON=$'     cri-o | 1.36.10-1.1 | https://download.opensuse.org/x Packages\n     cri-o | 1.36.1-1.1 | https://download.opensuse.org/x Packages'
# found <version>: the script's matcher applied to the listing above.
found() { awk -v v="$1-" 'index($3, v) == 1 {found = 1} END {exit !found}' <<< "${MADISON}"; }
check "1.36.10 is found in the listing" found 1.36.10
check "1.36.1 is found, and not by 1.36.10's line alone" found 1.36.1
check "1.36.9 is not found" bash -c "! awk -v v='1.36.9-' 'index(\$3, v) == 1 {found = 1} END {exit !found}' <<< '${MADISON}'"

# The schema knows the key, so a site can set it and a typo is refused by the strict configuration.
check "the schema has CRIO_VERSION" grep -q '^CRIO_VERSION	version	no	' "${ROOT}/schema/site.schema.tsv"
finish
