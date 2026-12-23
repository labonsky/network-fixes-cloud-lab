#!/usr/bin/env bash
# Run with sudo on the Debian 13 lab host. Never cycle the active link or reboot.
set -euo pipefail
die() { echo "Network setup: $*" >&2; exit 1; }
[[ $EUID == 0 && $(hostname -s) == labonsky-lab ]] || die 'Use sudo on labonsky-lab.'
source /etc/os-release
[[ $VERSION_CODENAME == trixie && $(dpkg --print-architecture) == amd64 ]] || die 'Expected Debian 13 amd64.'

# Require exactly one of each model. Their PCI bus numbers can change after a CMOS reset.
for id in 8126 8127; do
    mapfile -t ports < <(lspci -Dn -d "10ec:$id" | awk '{print $1}')
    [[ ${#ports[@]} == 1 ]] || die "Expected one 10ec:$id. Check onboard LAN settings in UEFI."
    if [[ $id == 8126 ]]; then
        port5=${ports[0]}
        name=lan5g
    else
        name=lan10g
    fi
    if [[ -e /sys/class/net/$name ]]; then
        [[ -d /sys/bus/pci/devices/${ports[0]}/net/$name ]] || die "$name is already in use."
    fi
done
nic=$(ls -1 "/sys/bus/pci/devices/$port5/net")
[[ $nic =~ ^(enp[0-9]+s0|lan5g)$ ]] || die 'Cannot identify the 5 GbE interface.'
ip -4 route show default | grep -w "dev $nic" >/dev/null || die 'Expected management on the RTL8126.'

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cfg=/etc/network/interfaces
rules=/etc/udev/rules.d/70-lab-ethernet.rules
hook=/etc/initramfs-tools/hooks/lab-ethernet
backup=/root/interfaces.before-lab-ethernet
# Accept the installer layout and our own configuration, including a rerun before reboot.
if compgen -G '/etc/network/interfaces.d/*' >/dev/null; then
    die 'Review interfaces.d before changing management.'
fi
cat > "$work/ten" <<'TEN'
allow-hotplug lan10g
iface lan10g inet manual
    pre-up sysctl -qw net.ipv6.conf.lan10g.accept_ra=0
    up ip link set dev lan10g up
    down ip link set dev lan10g down
TEN
if grep -qw lan10g "$cfg"; then
    cmp -s <(tail -n 5 "$cfg") "$work/ten" || die 'Unexpected 10 GbE configuration.'
    head -n -5 "$cfg" > "$work/base"
else
    cp "$cfg" "$work/base"
fi
old=$(awk '$1=="iface" && $2!="lo" {print $2}' "$work/base")
[[ $old == "$nic" || $old == lan5g ]] || die 'Unexpected management configuration.'
grep -Fxq "allow-hotplug $old" "$work/base" && grep -Fxq "iface $old inet dhcp" "$work/base" ||
    die 'Expected the Debian allow-hotplug DHCP configuration.'
sed -e "s/^allow-hotplug $old$/allow-hotplug lan5g/" -e "s/^iface $old inet dhcp$/iface lan5g inet dhcp/" "$work/base" > "$work/interfaces"
cat "$work/ten" >> "$work/interfaces"
for name in lan5g lan10g; do
    ifquery -i "$work/interfaces" --list --allow=hotplug | grep -x "$name"
done

# Run before Debian's 80-net-setup-link.rules. Match the PCI parent, never the bus number.
cat > "$work/70-lab-ethernet.rules" <<'RULES'
ACTION=="add", SUBSYSTEM=="net", SUBSYSTEMS=="pci", ATTRS{vendor}=="0x10ec", ATTRS{device}=="0x8126", NAME:="lan5g"
ACTION=="add", SUBSYSTEM=="net", SUBSYSTEMS=="pci", ATTRS{vendor}=="0x10ec", ATTRS{device}=="0x8127", NAME:="lan10g"
RULES
udevadm verify "$work/70-lab-ethernet.rules"
cat > "$work/hook" <<'HOOK'
#!/bin/sh
set -e
[ "${1:-}" != prereqs ] || exit 0
install -Dm644 /etc/udev/rules.d/70-lab-ethernet.rules "$DESTDIR/etc/udev/rules.d/70-lab-ethernet.rules"
HOOK

# Keep the known working kernel in GRUB. Only opt these packages into backports.
running=$(uname -r)
if [[ ! -e $backup ]]; then
    apt-mark manual "linux-image-$running"
    if [[ -d /lib/modules/$running/build ]]; then apt-mark manual "linux-headers-$running"; fi
fi
sourcefile=/etc/apt/sources.list.d/lab-backports.sources
if ! grep -qsE '^[^#]*[[:space:]]trixie-backports([[:space:]]|$)' /etc/apt/sources.list /etc/apt/sources.list.d/*; then
    [[ ! -e $sourcefile ]] || die "Review $sourcefile."
    cat > "$sourcefile" <<'APT'
Types: deb
URIs: https://deb.debian.org/debian
Suites: trixie-backports
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
APT
fi
apt-get -o APT::Update::Error-Mode=any update
apt-get install -y --no-remove linux-image-amd64/trixie-backports linux-headers-amd64/trixie-backports firmware-realtek/trixie-backports ethtool
kernel=$(dpkg-query -W -f='${Depends}' linux-image-amd64 | grep -oE 'linux-image-[0-9][^ ,:]*-amd64')
kernel=${kernel#linux-image-}
[[ -f /boot/vmlinuz-$kernel && -d /lib/modules/$kernel/build ]] || die "Check kernel and headers for $kernel."
modinfo -k "$kernel" -F alias r8169 | grep -i 'v000010ECd00008127'
compgen -G '/usr/lib/firmware/rtl_nic/rtl8127a-1.fw*' >/dev/null || die 'Missing RTL8127 firmware.'
modules=$(dkms status)
for module in it87 nvidia; do
    if grep -q "^$module/" <<< "$modules"; then
        dkms status -k "$kernel" | grep "^$module/.*: installed" || die "Check $module for $kernel."
    fi
done

# Save the original only once. Update all boot images so the fallback also uses lan5g.
if [[ ! -e $backup ]]; then
    [[ ! -e $rules && ! -e $hook ]] || die 'Check existing lab Ethernet files.'
    cp -a "$cfg" "$backup"
fi
# If rebuilding fails on initial setup, remove the new naming files and restore old boot images.
undo_staging() {
    rm -f "$rules" "$hook" "$cfg.lab-new"
    update-initramfs -u -k all || echo 'Rebuild failed. Do not reboot. Inspect initramfs from KVM.' >&2
}
if [[ $old != lan5g ]]; then trap 'undo_staging; rm -rf "$work"' EXIT; fi
install -Dm644 "$work/70-lab-ethernet.rules" "$rules"
install -Dm755 "$work/hook" "$hook"
update-initramfs -u -k all
for k in "$running" "$kernel"; do
    lsinitramfs "/boot/initrd.img-$k" | grep -F 'etc/udev/rules.d/70-lab-ethernet.rules'
done
install -m644 "$work/interfaces" "$cfg.lab-new"
mv -f "$cfg.lab-new" "$cfg"
trap 'rm -rf "$work"' EXIT
echo "Staged lan5g (DHCP) and lan10g (no DHCP) for $kernel. Keep KVM open for manual reboot."
