# network-fixes-could-lab

## TL;DR

- Keeps Ethernet names stable on the lab host when PCI bus numbers change.
- Matches each port by permanent MAC address using systemd `.link` files.
- Installs a [Debian Backports](https://backports.debian.org/Instructions/) kernel, headers and Realtek firmware if the current `r8169` driver lacks RTL8127 support.
- Leaves networking running. Changes take effect after a manual reboot.

| Interface | Controller | Role |
| --- | --- | --- |
| `lan5g` | RTL8126 · 5 GbE | Management, DHCP and default route |
| `lan10g` | RTL8127 · 10 GbE | No address configured |

## Install

- Keep the KVM console open and the 5 GbE cable connected. Enable both ports in UEFI.
- Keep matching `allow-hotplug` and `iface … inet dhcp` entries for the 5 GbE port in `/etc/network/interfaces`.
- [labonsky-bootstrap](https://github.com/labonsky/labonsky-bootstrap) runs [setup.sh](setup.sh). For a standalone run, use this checkout on Debian 13.

```fish
sudo bash setup.sh
```

- Reboot only after success and when prompted. Select the requested kernel in GRUB.
- If the first run installed a kernel, verify management access, then rerun the same command to bind the newly visible 10 GbE MAC. Reboot again if prompted.

## Verify

```fish
uname -r
ip -br link
ip route show default
```

- Expect the default route on `lan5g`. An unplugged `lan10g` can stay down.
- Missing PCI device? Check UEFI. Missing interface with a supported driver? Check `lspci -nnk` and `sudo journalctl -k -b`.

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
