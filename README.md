# network-fixes-could-lab

## TL;DR

- Keeps Ethernet names stable on the lab host when PCI bus numbers change.
- Matches each port by permanent MAC address using systemd `.link` files.
- Always installs the [Debian Backports](https://backports.debian.org/Instructions/) kernel, matching headers and Realtek firmware for RTL8127 support. APT skips packages that are already current.
- Leaves networking running. Changes take effect after a manual reboot.

| Interface | Controller | Role |
| --- | --- | --- |
| `lan5g` | RTL8126 · 5 GbE | Management, DHCP and default route |
| `lan10g` | RTL8127 · 10 GbE | No address configured |

## Install

- Needs matching `allow-hotplug` and `iface … inet dhcp` entries for the 5 GbE port in `/etc/network/interfaces`.
- [labonsky-bootstrap](https://github.com/labonsky/labonsky-bootstrap) runs [network-fixes-could-lab-setup.sh](network-fixes-could-lab-setup.sh). To run it alone from this checkout:

```fish
sudo bash network-fixes-could-lab-setup.sh
```

- Reboot after success when prompted.
- On a fresh install the 10 GbE MAC is only readable on the new kernel. Rerun the same command after that reboot to name the port, then reboot again.
- A rerun can install a newer Backports kernel.

## Verify

```fish
uname -r
ip -br link
ip route show default
```

- Expect the default route on `lan5g`. An unplugged `lan10g` can stay down.
- Missing 10 GbE interface on the new kernel? Check `lspci -nnk` and `sudo journalctl -k -b`.

## Recovery

- **On failure, stay on the running kernel.** Resolve errors from the console before rebooting.
- Naming or initial initramfs failure restores this run’s starting files and retries the rebuild. Confirm recovery succeeded.
- A later package or kernel failure leaves staged names in place. Package changes may persist.
- If the new kernel fails to boot, select the previous kernel under GRUB’s advanced options.

### Restore the original names

- At the console, check the backup and current PCI names first. These commands replace the interfaces file.

```fish
sudo cp -a /root/interfaces.before-lab-ethernet /etc/network/interfaces
and sudo rm -f /etc/systemd/network/10-lan5g.link /etc/systemd/network/10-lan10g.link
and sudo update-initramfs -u -k all
```

- Correct any stale DHCP interface name in `/etc/network/interfaces`.
- Confirm the image rebuild succeeded and the restored configuration matches the hardware before rebooting.
