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
# Require one matching pair of live declarations. A rerun may already say lan5g.
configured=$(awk -v nic="$nic5" '
    $1 == "allow-hotplug" && ($2 == nic || $2 == "lan5g") {
        hot = $2; count++; if (NF != 2) bad = 1
    }
    $1 == "iface" && ($2 == nic || $2 == "lan5g") {
        iface = $2; seen++; if (NF != 4 || $3 != "inet" || $4 != "dhcp") bad = 1
    }
    END {
        if (bad || count != 1 || seen != 1 || hot != iface) exit 1
        print iface
    }
' "$cfg") || die "Expected matching allow-hotplug and iface ... inet dhcp lines for $nic5 or lan5g."
if grep -rsE '^[[:space:]]*(iface|auto|allow-hotplug)[[:space:]]' /etc/network/interfaces.d |
    grep -Fw -e "$nic5" -e lan5g >/dev/null; then
    die "Move management configuration from interfaces.d to $cfg."
fi

# PCI devices are visible even before there is a driver or cable.
if [[ -z $nic10 ]]; then
    grep -ils '^pci:v000010ECd00008127' /sys/bus/pci/devices/*/modalias >/dev/null ||
        die 'RTL8127 absent from PCI. Check onboard LAN in UEFI.'
    if modinfo -F alias r8169 | grep -i 'v000010ECd00008127' >/dev/null; then
        die 'RTL8127 present and supported but no interface. Check lspci -nnk and journalctl -k for driver or firmware errors.'
    fi
fi

# Roll back to this run's starting point, including a previous successful first pass.
legacy=/etc/udev/rules.d/70-lab-ethernet.rules
hook=/etc/initramfs-tools/hooks/lab-ethernet
files=("$cfg" /etc/systemd/network/10-lan{5,10}g.link "$legacy" "$hook")
snapshot=$(mktemp -d)
trap 'rm -rf "$snapshot"' EXIT
for file in "${files[@]}"; do
    if [[ -e $file ]]; then cp -a --parents "$file" "$snapshot"; fi
done
[[ -e $backup ]] || cp -a "$cfg" "$backup"
rollback() {
    echo 'Staging failed. Restoring network files. Do not reboot.' >&2
    for file in "${files[@]}"; do
        if [[ -e $snapshot$file ]]; then
            cp -a "$snapshot$file" "$file"
        else
            rm -f "$file"
        fi
    done
    update-initramfs -u -k all || echo 'Boot image recovery failed. Repair it from KVM before rebooting.' >&2
    rm -rf "$snapshot"
}
trap rollback EXIT
mkdir -p /etc/systemd/network
write_link "$nic5" lan5g
if [[ -n $nic10 ]]; then write_link "$nic10" lan10g; fi
rm -f "$legacy" "$hook"
if [[ $configured != lan5g ]]; then
    sed -Ei "/^[[:space:]]*(allow-hotplug|iface)[[:space:]]/s/([[:space:]])$configured([[:space:]]|$)/\\1lan5g\\2/" "$cfg"
fi
update-initramfs -u -k all

# 2. Install a driver only when the RTL8127 still needs one.
if [[ -z $nic10 ]]; then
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
    kernel=$(dpkg-query -W -f='${Depends}' linux-image-amd64 | grep -oE 'linux-image-[0-9][^ ,:]*-amd64')
    kernel=${kernel#linux-image-}
    [[ -s /boot/vmlinuz-$kernel && -s /boot/initrd.img-$kernel ]] || die 'Missing new boot image.'
    modinfo -k "$kernel" -F alias r8169 | grep -i 'v000010ECd00008127' >/dev/null ||
        die "No RTL8127 support in $kernel."
fi

trap 'rm -rf "$snapshot"' EXIT
if [[ $nic5 == lan5g && $nic10 == lan10g ]]; then
    echo 'Both interface names are active.'
elif [[ -n $nic10 ]]; then
    echo 'Done. Reboot to apply the names.'
else
    echo "Boot $kernel, then run this script again to name the 10 GbE port."
fi
