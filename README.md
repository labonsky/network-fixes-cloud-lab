# Dual Ethernet on labonsky-lab

The [bootstrap](https://github.com/labonsky/labonsky-bootstrap) integration runs [setup.sh](setup.sh) on this Debian 13 host. Both onboard controllers must be enabled in UEFI. Leave the 5 GbE cable connected. The 10 GbE cable is optional during setup.

| Controller | Boot name | Configuration |
| --- | --- | --- |
| Realtek RTL8126 (10ec:8126) | lan5g | Existing ifupdown DHCP and management route |
| Realtek RTL8127 (10ec:8127) | lan10g | Link enabled, no DHCP, IPv6 router advertisements disabled |

udev matches the two distinct PCI device IDs. This works before the 10 GbE port has a Linux interface or a known MAC. The script expects one controller of each type. It keeps ifupdown and adds an initramfs hook so future kernels use the same names.

## Incident and status

The owner traced the change to a CMOS reset that enabled onboard 10 GbE in UEFI. On 21 December 2026 the RTL8126A was at 0000:10:00.0 (enp16s0). From the 22 December 15:06 CET boot it was at 0000:11:00.0 (enp17s0). The same MAC and kernel 6.12.122 appeared on both boots. DHCP recovered after updating the interface name. The 5 GbE link negotiated at full duplex. The RTL8127 was visible on PCI but absent from the running r8169 driver's device IDs. The new names, kernel and physical 10 GbE link await lab verification.

## Install

Confirm KVM console login and GRUB access first. Keep the current SSH session open. The installer expects the stock allow-hotplug DHCP stanza for the active RTL8126 and no extra files in interfaces.d. Do not combine this with the earlier manual rename procedure.

To apply only the network patch from this checkout, run as the regular sudo user.

```fish
sudo bash setup.sh
```

The installer keeps the running kernel on first install. It adds [Debian Backports](https://backports.debian.org/Instructions/) if needed, installs the backports kernel, headers and Realtek firmware, and checks r8169 plus registered NVIDIA and IT87 DKMS builds. It saves the first interfaces file at /root/interfaces.before-lab-ethernet. It stages both names for the next boot. It does not restart networking, change Tailscale or reboot.

If setup fails, stay on the running kernel and inspect the error and `dkms status`. APT changes can persist even after a failure. Check GRUB before restarting. After the final staging message, use `sudo reboot` with KVM open. Reconnect in a new SSH session.

```fish
uname -r
ip -br link
ip -4 route show default
sudo ethtool -i lan5g
sudo ethtool -i lan10g
dkms status
systemctl is-active tailscaled coolercontrold
nvidia-smi -L
```

Check lan5g has the default route, both interfaces use r8169 and both GPUs are listed if NVIDIA was installed. NO-CARRIER is expected on unplugged lan10g. When home, connect a known 10 GbE peer, keeping management connected. Run `sudo ethtool lan10g` and check for link detected, 10000Mb/s and full duplex. Recheck the default route. A negotiated link alone does not demonstrate throughput or IP connectivity.

## Recover through KVM

If the kernel fails, choose the previous working kernel in GRUB under Advanced options. With the naming rules installed it should still call the 5 GbE port lan5g. The original 6.12 driver may expose only that port.

To undo the naming change, first verify the backup and identify the current PCI path with `lspci -Dnnk`. Check the expected path name with `udevadm info -q property -p /sys/class/net/lan5g | grep ID_NET_NAME_PATH` when lan5g exists. Restore the backup and edit its two DHCP references if the path changed again.

```fish
sudo cp -a /root/interfaces.before-lab-ethernet /etc/network/interfaces
and sudo micro /etc/network/interfaces
and sudo rm -f /etc/udev/rules.d/70-lab-ethernet.rules /etc/initramfs-tools/hooks/lab-ethernet
and sudo update-initramfs -u -k all
```

Review the restored names, then reboot manually. This restores naming only. Backports packages and firmware stay installed. Avoid removing the fallback kernel. Only remove /etc/apt/sources.list.d/lab-backports.sources if this script created it and you no longer need backports updates.
