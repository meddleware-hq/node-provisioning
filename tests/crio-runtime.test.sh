#!/usr/bin/env bash
# CRI-O's runtime drop-in (03-crio.sh, /etc/crio/crio.conf.d/10-runtime.conf): an image pull that stops receiving data is cancelled
# after a bounded time instead of hanging forever, so kubelet pulls again. The drop-in is checked in the script's text: writing it
# needs root and a CRI-O install.
source "$(dirname "$0")/lib.sh"
S="${ROOT}/targets/ubuntu-server-26.04/node-setup/03-crio.sh"

# The drop-in's text as 03-crio.sh writes it: the lines between its heredoc start and the closing EOF.
DROPIN="$(awk '/^cat > \/etc\/crio\/crio.conf.d\/10-runtime.conf << EOF$/ {on = 1; next} on && /^EOF$/ {exit} on' "${S}")"
# The [crio.image] table of the drop-in, up to the next table header.
IMAGE_TABLE="$(awk '/^\[crio.image\]$/ {on = 1; next} on && /^\[/ {exit} on' <<< "${DROPIN}")"
# The configured timeout, unquoted ("60s"), or empty when the key is missing.
TIMEOUT="$(sed -n 's/^pull_progress_timeout = "\(.*\)"$/\1/p' <<< "${IMAGE_TABLE}")"

check "03-crio.sh writes the runtime drop-in" test -n "${DROPIN}"
check "the drop-in sets pull_progress_timeout in [crio.image]" test -n "${TIMEOUT}"
# 0 disables the timeout (CRI-O's default), which is the hang this setting exists to prevent.
check "the timeout is not zero" bash -c "[[ '${TIMEOUT}' =~ ^[1-9][0-9]*(s|m)$ ]]"
# A pull on a slow but working link keeps receiving data, so the timeout only needs to outlast a silent stall, not a whole pull.
check "the timeout is at most 5 minutes" bash -c "t='${TIMEOUT}'; n=\${t%[sm]}; [[ -n \$t ]] && { [[ \${t: -1} == s ]] && (( n <= 300 )) || { [[ \${t: -1} == m ]] && (( n <= 5 )); }; }"
check "the pause image is still pinned in the same table" grep -qF 'pause_image = "${PAUSE_IMAGE}"' <<< "${IMAGE_TABLE}"
finish
