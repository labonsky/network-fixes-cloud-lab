# network-fixes-cloud-lab

## TL;DR

- Uses permanent MACs in systemd `.link` files so PCI changes cannot rename the ports.
- Always installs the [Debian Backports](https://backports.debian.org/Instructions/) kernel, matching headers and Realtek firmware for RTL8127 support.
- Keeps networking up until you reboot.

| Interface | Controller | Role |
| --- | --- | --- |
| `lan5g` | RTL8126 · 5 GbE | Initial management, then unconfigured |
| `lan10g` | RTL8127 · 10 GbE | DHCP and default route after migration |

## Install

- Keep KVM available and leave 5 GbE connected. Connect the 10 GbE port to a network with DHCP and a gateway. Check any MAC-based reservation for the new port.
- Use one `allow-hotplug` and `iface … inet dhcp` pair in `/etc/network/interfaces`. A fresh Debian install can start on 5 GbE.
- [bootstrap-cloud-lab](https://github.com/labonsky/bootstrap-cloud-lab) runs [network-fixes-cloud-lab-setup.sh](network-fixes-cloud-lab-setup.sh). For a standalone run, use this checkout.

```fish
sudo bash network-fixes-cloud-lab-setup.sh
```

- A rerun can install a newer Backports kernel.

## Switch to 10 GbE

- If the driver or names are new, reboot after successful setup to load them.
- With DHCP still on `lan5g`, bring up the spare port without running a DHCP client. Allow the link to negotiate.

```fish
sudo ip link set dev lan10g up
ip -br link show lan10g
cat /sys/class/net/lan10g/speed
```

- At `10000` Mb/s, rerun setup. It saves `/root/interfaces.before-lan10g` and stages DHCP on `lan10g` for the next boot. It leaves the running route alone.
- With no carrier or a slower link, setup keeps the configured port. Link speed alone cannot confirm DHCP.
- Reboot with KVM open after the switch is staged. Reconnect from FW13 and verify before disconnecting 5 GbE. There is no automatic failover.

## Verify

```fish
uname -r
ip -br link
ip -4 -br address
ip -4 route show default
cat /sys/class/net/lan10g/speed
```

- Expect `10000`, an IPv4 lease and default route on `lan10g`, and no DHCP lease on `lan5g`.
- Missing 10 GbE interface on the new kernel? Check `lspci -nnk` and `sudo journalctl -k -b`.

## Recovery

- If 10 GbE loses access, reconnect 5 GbE and use KVM. Restore the saved 5 GbE configuration, keep the MAC names and reboot after the copy succeeds.

```fish
sudo cp -a /root/interfaces.before-lan10g /etc/network/interfaces
```

- Resolve errors from the console before rebooting.
- After a naming or initial initramfs failure, verify the automatic file restore and rebuild succeeded.
- Later failures leave staged names and may leave package changes.
- If the new kernel fails to boot, select the previous kernel under GRUB’s advanced options.

### Restore the original names

- Check the backup and current PCI names at the console before replacing the interfaces file.

```fish
sudo cp -a /root/interfaces.before-lab-ethernet /etc/network/interfaces
and sudo rm -f /etc/systemd/network/10-lan5g.link /etc/systemd/network/10-lan10g.link
and sudo update-initramfs -u -k all
```

- Correct any stale DHCP interface name in `/etc/network/interfaces`.
- Confirm the image rebuild succeeded and the restored configuration matches the hardware before rebooting.
