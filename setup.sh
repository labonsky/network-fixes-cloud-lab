#!/usr/bin/env bash
# Debian 13: bind NIC names to MAC addresses and install a kernel that supports the RTL8127.
# Changes apply at the next boot. Never restarts networking or reboots.
set -euo pipefail
shopt -s nullglob
die() { echo "Network setup: $*" >&2; exit 1; }

[[ $EUID == 0 ]] || die 'Run with sudo.'
[[ $(. /etc/os-release; echo "${VERSION_CODENAME:-}") == trixie ]] || die 'Expected Debian 13.'

cfg=/etc/network/interfaces
backup=/root/interfaces.before-lab-ethernet

# Print the interface that belongs to a Realtek PCI device ID.
find_nic() {
    local dev found=()
    for dev in /sys/class/net/*; do
        [[ -e $dev/device/vendor && -e $dev/device/device ]] || continue
        [[ $(<"$dev/device/vendor") == 0x10ec && $(<"$dev/device/device") == "0x$1" ]] || continue
        found+=("${dev##*/}")
    done
    (( ${#found[@]} <= 1 )) || die "Found more than one 10ec:$1."
    echo "${found[0]:-}"
}

# Bind a name to the MAC of an interface.
write_link() {
    local nic=$1 name=$2
    [[ $(<"/sys/class/net/$nic/addr_assign_type") == 0 ]] || die "$nic does not use its permanent MAC."
    printf '[Match]\nPermanentMACAddress=%s\n\n[Link]\nName=%s\n' \
        "$(<"/sys/class/net/$nic/address")" "$name" > "/etc/systemd/network/10-$name.link"
    echo "$name = $(<"/sys/class/net/$nic/address") (currently $nic)"
}

# 1. Static names. Check everything before writing.
nic5=$(find_nic 8126)
nic10=$(find_nic 8127)
[[ -n $nic5 ]] || die 'RTL8126 interface not found.'
grep -qwE "$nic5|lan5g" "$cfg" || die "$cfg does not configure $nic5."
if [[ $nic5 != lan5g ]] && grep -rqw "$nic5" /etc/network/interfaces.d; then
    die "Move the $nic5 configuration from interfaces.d to $cfg."
fi

mkdir -p /etc/systemd/network
write_link "$nic5" lan5g
if [[ -n $nic10 ]]; then write_link "$nic10" lan10g; fi
# Replaced by the .link files.
rm -f /etc/udev/rules.d/70-lab-ethernet.rules /etc/initramfs-tools/hooks/lab-ethernet

[[ -e $backup ]] || cp -a "$cfg" "$backup"
if [[ $nic5 != lan5g ]]; then sed -i "s/\b$nic5\b/lan5g/g" "$cfg"; fi
update-initramfs -u -k all

# 2. RTL8127 driver: r8169 from the backports kernel. Skip if the running kernel has it.
if ! modinfo -F alias r8169 | grep -i 'v000010ECd00008127' >/dev/null; then
    apt-mark manual "linux-image-$(uname -r)"    # keep the current kernel as a fallback
    if ! grep -rqsE '^[^#]*trixie-backports' /etc/apt/sources.list /etc/apt/sources.list.d; then
        cat > /etc/apt/sources.list.d/lab-backports.sources <<'APT'
Types: deb
URIs: https://deb.debian.org/debian
Suites: trixie-backports
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
APT
    fi
    apt-get update
    apt-get install -y --no-remove linux-image-amd64/trixie-backports \
        linux-headers-amd64/trixie-backports firmware-realtek/trixie-backports
fi

if [[ -n $nic10 ]]; then
    echo 'Done. Reboot to apply the names.'
else
    echo 'Done. Reboot, then run this script again to name the 10 GbE port.'
fi
