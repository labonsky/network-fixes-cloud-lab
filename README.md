# network-fixes-cloud-lab

## TL;DR

- Uses permanent MACs in systemd `.link` files so PCI changes cannot rename the ports.
- Always installs the [Debian Backports](https://backports.debian.org/Instructions/) kernel, matching headers and Realtek firmware for RTL8127 support.
- Keeps networking up until you reboot.

| Interface | Controller | Role |
| --- | --- | --- |
| `lan5g` | RTL8126 · 5 GbE | Management, DHCP and default route |
| `lan10g` | RTL8127 · 10 GbE | No address configured |

## Install

- Keep matching `allow-hotplug` and `iface … inet dhcp` entries for the 5 GbE port in `/etc/network/interfaces`.
- [bootstrap-cloud-lab](https://github.com/labonsky/bootstrap-cloud-lab) runs [network-fixes-cloud-lab-setup.sh](network-fixes-cloud-lab-setup.sh). For a standalone run, use this checkout.

```fish
sudo bash network-fixes-cloud-lab-setup.sh
```

- A rerun can install a newer Backports kernel.

## Reboot when prompted

- If setup fails, stay on the running kernel and follow [recovery](#recovery).
- Boot the requested kernel.
- If prompted, rerun the installer after reboot to bind the newly visible `lan10g` MAC.
- Reboot for name changes only when prompted.

## Verify

```fish
uname -r
ip -br link
ip route show default
```

- Expect the default route on `lan5g`. An unplugged `lan10g` can stay down.
- Missing 10 GbE interface on the new kernel? Check `lspci -nnk` and `sudo journalctl -k -b`.

## Recovery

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
