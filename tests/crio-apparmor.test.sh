#!/usr/bin/env bash
# The AppArmor profile CRI-O uses for containers (03-crio.sh): the profile lets a container's processes signal each other
# when their label is stacked (`<name>//&crun`), keeps CRI-O's protections, and 03-crio.sh names it consistently and starts
# CRI-O only after AppArmor has loaded profiles.
source "$(dirname "$0")/lib.sh"
D="${ROOT}/targets/ubuntu-server-26.04/node-setup"
P="${D}/crio-stacked-default.apparmor"
S="${D}/03-crio.sh"

check "the profile file exists" test -s "${P}"
check "the profile is named crio-stacked-default" grep -q '^profile crio-stacked-default ' "${P}"
# The one change from CRI-O's built-in profile: signal and ptrace peers match the profile stacked with another one.
check "signals between the profile's own processes match a stacked label" grep -qF 'signal (send,receive) peer=crio-stacked-default{,//&**},' "${P}"
check "ptrace between the profile's own processes matches a stacked label" grep -qF 'ptrace (trace,read) peer=crio-stacked-default{,//&**},' "${P}"
# No rule may still name the exact built-in peer, which would be the original bug.
check "no rule keeps the exact-name peer" bash -c "! grep -E '^[[:space:]]*(signal|ptrace) .*peer=crio-stacked-default,' '${P}'"
# CRI-O's protections stay: writes under /proc and /sys, mounts, and the kernel's security directory.
for rule in 'deny mount,' 'deny @{PROC}/sysrq-trigger rwklx,' 'deny /sys/kernel/security/** rwklx,' 'deny /sys/firmware/** rwklx,' 'deny @{PROC}/kcore rwklx,'; do
  check "the profile still has: ${rule}" grep -qF "${rule}" "${P}"
done
# Where the parser exists the profile must compile (-Q: do not load it, -T: no cache; needs no privilege).
if command -v apparmor_parser >/dev/null 2>&1; then
  check "apparmor_parser accepts the profile" apparmor_parser -QT "${P}"
else
  echo "  skip: no apparmor_parser here (the profile is compiled on the node)"
fi
# 03-crio.sh installs it, names it in CRI-O's configuration and orders CRI-O after AppArmor.
check "03-crio.sh installs the profile file" grep -qF '/etc/apparmor.d/crio-stacked-default' "${S}"
check "03-crio.sh loads the profile before CRI-O starts" bash -c "[[ \$(grep -n 'apparmor_parser -r' '${S}' | head -1 | cut -d: -f1) -lt \$(grep -n 'systemctl enable --now crio' '${S}' | head -1 | cut -d: -f1) ]]"
check "03-crio.sh sets apparmor_profile to the profile" grep -qF 'apparmor_profile = "crio-stacked-default"' "${S}"
check "03-crio.sh starts CRI-O after apparmor.service" grep -qF 'After=apparmor.service' "${S}"
check "03-crio.sh does nothing on a host without AppArmor" grep -qF '[[ -d /sys/kernel/security/apparmor ]]' "${S}"
finish
