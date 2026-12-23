# Debian 13 dual Ethernet recovery

Keep the connected 5 GbE port as the only management uplink. Bring up the second controller without adding a route or changing the switch. The owner recovered connectivity by changing enp16s0 to enp17s0 in ifupdown. The boot journals show the same RTL8126A with the same permanent MAC at 0000:10:00.0 (enp16s0) on 21 December and 0000:11:00.0 (enp17s0) from the 22 December 15:06 CET boot onward. All nine recorded boots used 6.12.122+deb13-amd64. The PCI path changed and the old DHCP configuration no longer matched. What triggered PCI renumbering remains unknown.

The initial inventory on 23 December 2026 confirmed a 5 Gbps full-duplex RTL8126 link using r8169 and DHCP via allow-hotplug. The RTL8127 appeared on PCI without a bound driver. The running 6.12.122 kernel's r8169 aliases omitted 10ec:8127. Rename, kernel upgrade and 10 GbE tests are pending.

Use the physical host's KVM console. Confirm you can log in and reach GRUB before making changes. From Fish run `bash` once, then use Bash throughout, including after each reboot. Run blocks separately. Stop on any failed check.

## 1. Identify the ports without changing networking

```bash
hostname
uname -r
ip -br link
ip -4 route show default
lspci -Dnnk | grep -A3 -i ethernet
sudo grep -REn '^[[:space:]]*(auto|allow-hotplug|iface|source|rename|mapping)|enp1[67]s0' /etc/network/interfaces /etc/network/interfaces.d
sudo journalctl --list-boots --no-pager | tail -10
sudo journalctl -k -b --no-pager | grep -Ei 'r8169|rtl812|renamed from|firmware.*rtl'
modinfo -F alias r8169 | grep -i 8127
dkms status
df -h /boot /
```

Compare a known good boot with the incident boot using `sudo journalctl -k -b BOOT_ID` and the same log filter. Compare MACs when available. An empty alias check is expected on an older driver.

- **No second Ethernet controller in lspci** — check onboard LAN enablement in UEFI through KVM and PCI enumeration first. An unplugged cable should not hide a PCI device.
- **Different PCI ID** — identify its driver before using the RTL8127 steps.
- **10ec:8127 already bound** — check firmware and the interface under /sys/class/net. Skip the kernel upgrade if it works.
- **10ec:8127 unbound and no matching alias** — follow the backports path below. Never blacklist r8169. Both ports may need it.

## 2. Stabilize 5 GbE on the current kernel

Keep ifupdown. Confirm the default route uses enp17s0 and this is the connected 5 GbE port. If the name differs, substitute the verified name. Install ethtool only if missing.

```bash
command -v ethtool || sudo apt-get install --no-remove ethtool
sudo ethtool -i enp17s0
sudo ethtool -P enp17s0
sudo ethtool enp17s0
sudo grep -RnwE 'enp16s0|enp17s0|lan5g' /etc/network /etc/systemd/network /etc/udev/rules.d
ip link show lan5g
```

The last command should report no existing lan5g. Stop if the permanent address is unavailable, zero, or ambiguous. The following assumes all live references are in /etc/network/interfaces and no conflicting naming rule exists. If other files reference the old name, inspect them before continuing.

**Recovery** — from KVM, restore the saved interfaces file, remove only the new 10-lan5g.link, rebuild the initramfs and reboot. The exact commands are below. Keep the backup outside interfaces.d.

```bash
(
  set -eu
  test "$(hostname -s)" = labonsky-lab
  mac=$(sudo ethtool -P enp17s0 | awk '/Permanent address:/ {print $3}')
  [[ $mac =~ ^([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}$ && $mac != 00:00:00:00:00:00 ]]
  test "$(cat /sys/class/net/enp17s0/carrier)" = 1
  ip -4 route show default | grep -qw enp17s0
  test ! -e /sys/class/net/lan5g
  sudo test ! -e /root/interfaces.before-lan5g
  sudo test ! -e /etc/systemd/network/10-lan5g.link
  sudo grep -qw enp17s0 /etc/network/interfaces
  sudo ifquery --list --allow=hotplug | grep -x enp17s0
  sudo cp -a /etc/network/interfaces /root/interfaces.before-lan5g
  sudo mkdir -p /etc/systemd/network
  printf '[Match]\nPermanentMACAddress=%s\n\n[Link]\nName=lan5g\n' "$mac" |
    sudo tee /etc/systemd/network/10-lan5g.link
  sudo sed -i 's/\benp17s0\b/lan5g/g' /etc/network/interfaces
  sudo ifquery --list --allow=hotplug | grep -x lan5g
  sudo update-initramfs -u -k "$(uname -r)"
  sudo lsinitramfs "/boot/initrd.img-$(uname -r)" | grep -F 10-lan5g.link
)
```

Inspect the output and the saved configuration. Do not restart networking live. If the block failed after editing, restore before rebooting. On success run `sudo reboot` with KVM open. Check the same kernel booted, then verify the route, address and a fresh Tailscale SSH login from the workstation.

```bash
uname -r
ip -br address show lan5g
ip -4 route show default
sudo ethtool -P lan5g
systemctl is-active tailscaled
```

**Only for rollback of the rename**, while still on the original kernel and with the backup present, confirm the prior name still identifies the connected port. If the PCI path changed again, adapt the restored name at the console.

```bash
sudo cp -a /root/interfaces.before-lan5g /etc/network/interfaces &&
sudo rm -f /etc/systemd/network/10-lan5g.link &&
sudo update-initramfs -u -k "$(uname -r)" &&
sudo reboot
```

## 3. Add a kernel with native RTL8127 support

Keep the working kernel and headers installed. If the new kernel fails, reboot via KVM and select the recorded old kernel under GRUB → Advanced options for Debian GNU/Linux. Do not run autoremove. This fallback does not revert firmware packages. Record the old firmware version before upgrading.

```bash
uname -r
dpkg-query -W firmware-realtek
ls -lh /boot/vmlinuz-* /boot/initrd.img-*
sudo apt-mark manual "linux-image-$(uname -r)" "linux-headers-$(uname -r)"
grep -Rs trixie-backports /etc/apt/sources.list /etc/apt/sources.list.d/
```

Only if no active trixie-backports source exists, add this file. To undo the source addition remove only this file and run sudo apt update. Removing a source leaves installed packages in place.

```bash
sudo test ! -e /etc/apt/sources.list.d/lab-backports.sources &&
printf '%s\n' 'Types: deb' 'URIs: https://deb.debian.org/debian' 'Suites: trixie-backports' 'Components: main non-free-firmware' 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' |
  sudo tee /etc/apt/sources.list.d/lab-backports.sources
```

```bash
sudo apt-get update &&
apt-cache policy linux-image-amd64 linux-headers-amd64 firmware-realtek &&
sudo apt-get -s --no-remove install linux-image-amd64/trixie-backports linux-headers-amd64/trixie-backports firmware-realtek/trixie-backports
```

Check for matching image and headers, no removals, enough /boot space and no unrelated upgrades. Review changes to firmware shared with the 5 GbE port. If all checks pass, install and review the interactive confirmation.

```bash
sudo apt-get --no-remove install linux-image-amd64/trixie-backports linux-headers-amd64/trixie-backports firmware-realtek/trixie-backports
ls -1 /boot/vmlinuz-*
dkms status
```

Before rebooting, enter the new kernel release exactly as listed after vmlinuz-. Require both NVIDIA and IT87 DKMS entries to say installed for that release. Check for the RTL8127 alias, firmware, the new naming rule and a GRUB entry for both kernels.

```bash
read -rp 'New kernel release: ' k
dkms status -k "$k"
modinfo -k "$k" -F alias r8169 | grep -i 8127
modinfo -k "$k" -F filename nvidia
modinfo -k "$k" -F filename it87
ls /usr/lib/firmware/rtl_nic/rtl8127a-1.fw*
sudo lsinitramfs "/boot/initrd.img-$k" | grep -F 10-lan5g.link
sudo grep -F 'menuentry ' /boot/grub/grub.cfg | grep 'with Linux'
```

If any check fails, keep running the current kernel and investigate before rebooting. A new kernel can become the default even after a partial installation. On success run `sudo reboot` with KVM open. Verify management again, then inspect both controllers without a second cable.

```bash
uname -r
ip -br address
ip -4 route show default
lspci -Dnnk | grep -A3 -i ethernet
ls -d /sys/bus/pci/devices/*/net/*
sudo journalctl -k -b --no-pager | grep -Ei 'r8169|rtl812|firmware.*rtl'
dkms status
nvidia-smi -L
systemctl is-active coolercontrold tailscaled
```

Match the 10ec:8127 PCI address to its net directory. Expect a bound driver and a network interface. DOWN or NO-CARRIER is fine while unplugged. Verify a new SSH connection. Do not give the second port DHCP or a default route.

## 4. At home, verify the physical 10 GbE link

Keep 5 GbE connected. Use a known 10 GbE peer and cable. Confirm the second interface is unmanaged, has no address or default route, and is initially down. Enter its verified name. These commands temporarily raise only the RTL8127 interface. Use an isolated peer or a network without IPv6 router advertisements for this test.

```bash
(
  set -eu
  read -rp 'Verified 10 GbE interface: ' nic
  test "$nic" != lan5g
  [[ $nic =~ ^[[:alnum:]_.-]+$ ]]
  if ip -o link show up dev "$nic" | grep -q .; then echo "Already up. Stop."; exit 1; fi
  test "$(cat "/sys/class/net/$nic/device/vendor")" = 0x10ec
  test "$(cat "/sys/class/net/$nic/device/device")" = 0x8127
  sudo ip link set dev "$nic" up
  trap 'sudo ip link set dev "$nic" down' EXIT
  read -rp 'Connect the cable, wait for negotiation and press Enter. ' _
  sudo ethtool "$nic"
  ip -4 route show default
  ip -6 route show default
)
```

Look for Link detected yes, 10000Mb/s and full duplex. The block returns the port to DOWN. A lower speed means the negotiated link is slower. This check does not measure throughput. Leave permanent 10 GbE addressing until its role is agreed.

## References

- [Debian Backports](https://backports.debian.org/Instructions/)
- [Debian udev link rules](https://manpages.debian.org/trixie/udev/systemd.link.5.en.html)
- [Linux 6.18 r8169 source](https://github.com/torvalds/linux/blob/v6.18/drivers/net/ethernet/realtek/r8169_main.c)
- [Debian Realtek firmware files](https://packages.debian.org/trixie-backports/all/firmware-realtek/filelist)
