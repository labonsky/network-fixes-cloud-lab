# Dual Ethernet on labonsky-lab

[setup.sh](setup.sh) does two things on Debian 13:

1. Binds static interface names to MAC addresses.
2. Installs a kernel with a driver for the 10 GbE port.

| Port | Controller | Name |
| --- | --- | --- |
| 5 GbE | Realtek RTL8126 | `lan5g` |
| 10 GbE | Realtek RTL8127 | `lan10g` |

## Why

- Default names such as `enp16s0` contain the PCI bus number. When that number changes, the network configuration points at an interface that no longer exists.
- Debian 13's 6.12 kernel has no RTL8127 driver. The `r8169` module in the [backports](https://backports.debian.org/Instructions/) kernel supports it.

## Install

Have console access ready, because the names change at the next boot.

```fish
sudo bash setup.sh
```

Only reboot after setup succeeds and asks you to. Use `sudo reboot` with KVM open. If the installer names a new kernel, boot that version and check `uname -r` and the management route. Run `sudo bash setup.sh` again from this checkout once the driver exposes the 10 GbE MAC. Reboot once more if prompted.

If the RTL8127 is missing from PCI, check onboard LAN in UEFI. If the running driver supports it but no interface appears, inspect `lspci -nnk` and `sudo journalctl -k -b` before retrying.

If naming or the initial initramfs rebuild fails, the installer restores the network files from the start of this run and retries the rebuild. Once that rebuild succeeds, the names stay in place even if APT or the new kernel checks fail. Package changes may persist. Keep the current kernel running and resolve the error through KVM before rebooting.

The script keeps the DHCP configuration of the 5 GbE port under its new name. It does not configure `lan10g`.

## Verify

```fish
uname -r
ip -br link
ip route show default
```

The default route should use `lan5g`. `lan10g` can be down.

## Undo the names

Run at the console. If the bus number has changed since the backup, correct the interface name in `/etc/network/interfaces` before rebooting.

```fish
sudo cp -a /root/interfaces.before-lab-ethernet /etc/network/interfaces
and sudo rm -f /etc/systemd/network/10-lan5g.link /etc/systemd/network/10-lan10g.link
and sudo update-initramfs -u -k all
```

Verify the restored DHCP name and successful image rebuild before running `sudo reboot`. If the new kernel does not boot, choose the previous one in GRUB under Advanced options.
