# network-fixes-cloud-lab

- Debian 13 with ifupdown and ifenslave. Only `bond0` requests DHCP.
- `lan10g` (RTL8127) is preferred whenever its link is up. `lan5g` (RTL8126) takes over on carrier loss.
- Link checks run every 100 ms. A failed gateway or upstream path with carrier still present does not trigger failover.
- Permanent MAC-based names survive PCI changes. Setup installs the Backports kernel, headers and Realtek firmware.

## Install

- Keep KVM open. Connect both ports to the same untagged LAN with DHCP. Leave switch aggregation and LACP off.
- Start with one `allow-hotplug` and `iface … inet dhcp` pair on either port. The working 10 GbE configuration is accepted.
- [Bootstrap](https://github.com/labonsky/bootstrap-cloud-lab) runs the installer. To stage just networking from this checkout, run

```fish
sudo bash network-fixes-cloud-lab-setup.sh
```

- Setup leaves the running route alone. A rerun can upgrade the kernel.
- If the RTL8127 needs the new kernel first, reboot on 5 GbE and rerun when prompted.
- After successful staging, reboot with KVM available. The DHCP address can change.

## Verify

```fish
cat /proc/net/bonding/bond0
ip -4 -br address
ip -4 route show default
```

- Expect active-backup, both members up, and `lan10g` active at 10000 Mb/s. Check that the LAN lease and default route use `bond0`.
- With KVM open and the standby link up, unplug only 10 GbE. Verify `lan5g` becomes active and open a new SSH session from FW13.
- Reconnect 10 GbE and repeat the checks. Expect `lan10g` active again.

## Recovery

- If staging fails, stay on the running kernel. Check any initramfs recovery errors before rebooting.
- If the new kernel fails, select the previous one in GRUB.
- To undo the bond from KVM, check the saved DHCP port and reconnect its cable. Restore the file and reboot only after the copy succeeds.

```fish
sudo cat /root/interfaces.before-bond0
sudo cp -a /root/interfaces.before-bond0 /etc/network/interfaces
```

- Keep the MAC bindings for this rollback. Rerunning setup stages the bond again.

### Restore the original names

- Check the backup and current PCI names at the console before replacing the interfaces file.

```fish
sudo cp -a /root/interfaces.before-lab-ethernet /etc/network/interfaces
and sudo rm -f /etc/systemd/network/10-lan5g.link /etc/systemd/network/10-lan10g.link
and sudo update-initramfs -u -k all
```

- Correct any stale DHCP interface name in `/etc/network/interfaces`.
- Confirm the image rebuild succeeded and the restored configuration matches the hardware before rebooting.
