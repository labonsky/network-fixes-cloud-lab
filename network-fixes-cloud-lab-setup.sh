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
    # Bond members can share the active MAC. Keep their original permanent bindings.
    if [[ -d /sys/class/net/$nic/bonding_slave ]]; then
        [[ $nic == "$name" && -s /etc/systemd/network/10-$name.link ]] ||
            die "Missing permanent name binding for $nic."
        return
    fi
    [[ $(<"/sys/class/net/$nic/addr_assign_type") == 0 ]] || die "$nic does not use its permanent MAC."
    printf '[Match]\nPermanentMACAddress=%s\n\n[Link]\nName=%s\n' \
        "$(<"/sys/class/net/$nic/address")" "$name" > "/etc/systemd/network/10-$name.link"
    echo "$name = $(<"/sys/class/net/$nic/address") (currently $nic)"
}

# 1. Static names. Check everything before writing.
nic5=$(find_nic 8126)
nic10=$(find_nic 8127)
[[ -n $nic5 ]] || die 'RTL8126 interface not found.'
bond=$(cat <<'BOND'
auto bond0
iface bond0 inet dhcp
    bond-mode active-backup
    bond-miimon 100
    bond-updelay 200
    bond-slaves lan10g lan5g
    bond-primary lan10g
BOND
)

# A rerun accepts the managed bond or one physical DHCP port, never both.
configured=$(awk -v five="$nic5" -v ten="$nic10" -v bond="$bond" '
    function lab(n) { return n != "" && (n == "bond0" || n == five || n == ten || n == "lan5g" || n == "lan10g") }
    # Removing a DHCP declaration would attach its options to a different interface.
    NF == 0 || $1 ~ /^#/ { next }
    $1 ~ /^(iface|mapping|auto|allow-.+|source|source-directory)$/ { managed = 0 }
    managed { bad = 1 }
    $1 == "auto" || $1 == "allow-auto" || $1 == "allow-hotplug" {
        for (i = 2; i <= NF; i++) if (lab($i)) {
            if ($1 != ($i == "bond0" ? "auto" : "allow-hotplug") || NF != 2) bad = 1
            hot = $i; count++
        }
    }
    $1 == "iface" && lab($2) {
        managed = 1; iface = $2; seen++; if (NF != 4 || $3 != "inet" || $4 != "dhcp") bad = 1
    }
    $1 == "auto" && $2 == "bond0" {
        n = split(bond, lines, "\n")
        for (i = 2; i <= n; i++) if (getline <= 0 || $0 != lines[i]) exit 1
        managed = 1; iface = "bond0"; seen++
    }
    END {
        if (bad || count != 1 || seen != 1 || hot != iface) exit 1
        print iface
    }
' "$cfg") || die "Expected the managed bond or one allow-hotplug DHCP pair without extra options in $cfg."
if grep -rsE '^[[:space:]]*(iface|auto|allow-auto|allow-hotplug)[[:space:]]' /etc/network/interfaces.d |
    grep -Fw -e "$nic5" -e "${nic10:-lan10g}" -e lan5g -e lan10g -e bond0 >/dev/null; then
    die "Move management configuration from interfaces.d to $cfg."
fi
uplink=lan5g
if [[ $configured == bond0 ]]; then
    uplink=bond0
elif [[ $configured == lan10g || $configured == "$nic10" ]]; then
    [[ -n $nic10 ]] || die 'Configured RTL8127 missing. Check the driver from KVM.'
    uplink=lan10g
fi

# Only rewrite the two validated declarations. Leave the live network alone.
rename_dhcp() {
    sed -Ei "s/^([[:space:]]*(allow-hotplug|iface)[[:space:]]+)$1([[:space:]]|$)/\\1$2\\3/" "$cfg"
}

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
if [[ $configured != "$uplink" ]]; then rename_dhcp "$configured" "$uplink"; fi
update-initramfs -u -k all
trap 'rm -rf "$snapshot"' EXIT

# 2. Always install the RTL8127 driver: Backports kernel, matching headers and Realtek firmware.
apt-mark manual "linux-image-$(uname -r)"    # keep the current kernel as a fallback
cat > /etc/apt/sources.list.d/lab-backports.sources <<'APT'
Types: deb
URIs: https://deb.debian.org/debian
Suites: trixie-backports
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
APT
apt-get update
apt-get install -y --no-remove ifenslave linux-image-amd64/trixie-backports \
    linux-headers-amd64/trixie-backports firmware-realtek/trixie-backports
kernel=$(dpkg-query -W -f='${Depends}' linux-image-amd64 | grep -oE 'linux-image-[0-9][^ ,:]*-amd64')
kernel=${kernel#linux-image-}
[[ -s /boot/vmlinuz-$kernel && -s /boot/initrd.img-$kernel ]] || die 'Missing new boot image.'
modinfo -k "$kernel" -F alias r8169 | grep -i 'v000010ECd00008127' >/dev/null ||
    die "No RTL8127 support in $kernel."

# 3. Keep the existing route until reboot. Save a single-port recovery config.
modinfo -k "$kernel" bonding >/dev/null || die "No bonding module in $kernel."
if [[ $uplink == bond0 ]]; then
    echo 'Active-backup bond already configured.'
elif [[ -z $nic10 ]]; then
    [[ $(uname -r) != "$kernel" ]] || die "No RTL8127 interface on $kernel."
    echo 'Keep 5 GbE connected. Rerun after reboot to bind the RTL8127 and stage bond0.'
else
    cp -a "$cfg" /root/interfaces.before-bond0
    sed -E "/^[[:space:]]*(allow-hotplug|iface)[[:space:]]+$uplink([[:space:]]|$)/d" "$cfg" > "$snapshot/interfaces"
    printf '\n%s\n' "$bond" >> "$snapshot/interfaces"
    ifquery -i "$snapshot/interfaces" bond0 >/dev/null
    install -m 0644 "$snapshot/interfaces" "$cfg.new"
    mv -f "$cfg.new" "$cfg"
    echo "DHCP staged on bond0. Keep KVM open and reboot. Recovery port: $uplink."
fi
if [[ $(uname -r) != "$kernel" ]]; then
    echo "Reboot into $kernel."
fi
