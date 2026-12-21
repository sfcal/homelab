# Provision a CM5 over the Network

Netboot-provision (or re-image) a Raspberry Pi Compute Module 5 time-server node to a fresh Ubuntu install on its eMMC. Covered nodes and their identities live in `cm5_hosts` in `ansible/inventory/group_vars/site_ldn/infra_netboot/vars.yml` (currently `CM1`, `10.3.30.11` and `CM2`, `10.3.30.12`).

## How It Works

The Pi EEPROM bootloader is not UEFI — it never runs netboot.xyz or iPXE, and Ubuntu for Pi ships as a preinstalled image, not an installer. The netboot VM (`10.3.20.60`) therefore serves a parallel Pi boot tree next to the existing x86 flow:

```mermaid
graph LR
    CM5["CM5\n(VLAN 30)"] -->|"TFTP: <short-serial>/config.txt\nkernel + initramfs + dtb"| NB["netboot VM\n10.3.20.60"]
    CM5 -->|"HTTP :8080\nmodloop / apkovl / img.xz / seed"| NB
```

1. The bootloader TFTP-fetches boot files from a directory named after the **last 8 hex digits** of the module serial (`89c03c1a/` for CM1). Other VLAN 30 clients are unaffected — the Pi ignores the UniFi boot filename option, and x86 clients never request Pi paths.
2. It boots a tiny Alpine Linux flasher (kernel + initramfs over TFTP; module image and flash script over HTTP).
3. The flasher streams `ubuntu-26.04-preinstalled-server-arm64+raspi.img.xz` from the netboot VM straight onto `/dev/mmcblk0`, then writes the node's cloud-init seed (hostname, static IP, SSH keys) onto the `system-boot` FAT partition, and reboots into the fresh OS.

**Always armed, by design.** The per-serial payload is permanently served, but `BOOT_ORDER=0xf2461` tries eMMC → NVMe → USB → network, so a healthy node never netboots. Only a blank or unbootable module falls through — and then it provisions itself, zero-touch. The trade-off is deliberate: an eMMC that stops booting gets *reflashed*, not debugged. To exempt one node without removing its payload, drop a file named `disabled` in `/srv/netbootxyz/assets/cm5/<full-serial>/` on the netboot VM.

**Interrupted flashes are safe.** The flasher zeroes the partition table first and writes it back **last**, so a power cut mid-flash always leaves the eMMC non-bootable — the boot loop re-enters the flasher and retries.

## One-time EEPROM prerequisites (per CM5)

The Pi bootloader is not reliably served by the UDM's DHCP boot option, so the TFTP server is pinned in EEPROM. On the node (or via the ptp-experiments EEPROM provisioning):

```bash
sudo rpi-eeprom-config --edit
```

Add alongside the existing `BOOT_ORDER`:

```
TFTP_IP=10.3.20.60
TFTP_FILE_TIMEOUT=60000
BOOT_WATCHDOG_TIMEOUT=300
```

Keep `NETWORK` (nibble `2`) in `BOOT_ORDER` — it is the terminal fallback this whole flow depends on. Verify after reboot with `vcgencmd bootloader_config`.

## Provision a blank module

Nothing to do: publish its identity and deploy, then plug it in. It falls through to network boot and flashes itself.

1. Add the module to `cm5_hosts` (full 16-hex serial from `cat /proc/device-tree/serial-number`, or the sticker) with hostname/IP/gateway/nameserver.
2. `task ansible:deploy-netboot ENV=ldn` (first run downloads the ~90 MB Alpine tarball and ~1.4 GB Ubuntu image onto the netboot VM).
3. Power the module on VLAN 30. Flash takes roughly 5–10 minutes; it comes up on its static IP with SSH keys installed.

## Re-image a working node (manual, deliberate)

A healthy node never netboots on its own. Trigger it from the node — preferred (one-shot, auto-clearing, falls back to the old OS if the flasher fails to load):

```bash
ssh sfcal@10.3.30.11 'sudo vcmailbox 0x0003808b 4 4 0xf12 && sudo reboot'
```

`0xf12` = try NETWORK first, then eMMC, this boot only (`set_reboot_order`, EEPROM ≥ 2025-01-14). Fallback for older firmware — on Pi 5-family, `config.txt` presence *is* the bootability test:

```bash
ssh sfcal@10.3.30.11 'sudo mv /boot/firmware/config.txt /boot/firmware/config.txt.disarmed && sudo reboot'
```

(The flasher restores a fresh `config.txt` by reflashing; there is no undo short of moving the file back before rebooting.)

After the reflash, re-run the ptp-experiments Ansible — the flash resets the tryboot A/B state (`autoboot.txt`, `current/`, `new/`) to the stock single-boot layout.

## Compute Module 4s (wil)

wil's netboot VM (`10.2.20.60`) serves the same flow to the six cluster modules there: four Compute Module 4s (`node01` to `node04`) and two CM5s (`node05`, `node06`), all booting from NVMe. They cannot use ldn's VM: TFTP does not cross the site link. They are listed in `cm5_hosts` in `ansible/inventory/group_vars/site_wil/infra_netboot/vars.yml`, numbered by switch port (port 1 is `node01` at `10.2.60.11`, port 6 is `node06` at `10.2.60.16`), and deployed with `task ansible:deploy-netboot ENV=wil`. In the Ansible inventory they are the group `infra_k3s` (and under `[site_wil]`); no playbook targets them yet, and k3s is not installed. All six were flashed this way on 2026-12-18, five of them at once: about five minutes from the reboot to SSH on the new Ubuntu for a CM4, about three for a CM5. The bootloader tries its other boot devices first and reaches the network about a minute after the reboot.

Everything above applies, with these differences:

- **Boot files.** A CM4 keeps no firmware in its EEPROM: it fetches `start4.elf`, `fixup4.dat` and `bcm2711-rpi-cm4.dtb` from its TFTP directory before the kernel. The playbook puts them in every per-serial directory.
- **Target disk.** The flasher writes the eMMC (`/dev/mmcblk0`) unless the host's entry names another disk. The CM4s have `disk: /dev/nvme0n1`.
- **EEPROM.** Their `BOOT_ORDER` ends with network (`0xf25416`: NVMe, SD/eMMC, USB, then network; the CM5s have `0xf2416`, the same order), but no TFTP server is set from the factory and wil's DHCP names the gateway. Add these once per module, then reboot:

    ```
    TFTP_IP=10.2.20.60
    TFTP_FILE_TIMEOUT=60000
    ```

    On a CM4 the update tool does nothing until it is told to: `sudo CM4_ENABLE_RPI_EEPROM_UPDATE=1 rpi-eeprom-config --edit`. Check the result after the reboot with `vcgencmd bootloader_config`. The tool writes the settings into the newest bootloader image of the installed `rpi-eeprom` package, so on Ubuntu 26.04 the change also updates the bootloader. Since 2026-12-18 the four CM4s run 2026-01-09 with identical settings and the two CM5s 2025-12-08 with identical settings; the two types use different bootloader images, so their versions differ. To write a chosen version, build the image and stage it: `rpi-eeprom-config --config boot.conf --out new.bin <package image>`, then `sudo CM4_ENABLE_RPI_EEPROM_UPDATE=1 rpi-eeprom-update -d -f new.bin`, reboot, and `rpi-eeprom-update -r` to remove the staged files. A fresh Ubuntu 26.04 starts its first automatic upgrade a few minutes after boot (about 210 packages and a kernel: an hour on a CM4, twenty minutes on a CM5); let it finish before that reboot. With `TFTP_IP` set, UniFi's ordinary DHCP answer is enough: wil's network has no Network Boot option.

- **Re-imaging a working CM4.** The one-shot `vcmailbox` boot order is documented for the Pi 5 family only. Blank the partition table instead, which is also the flasher's own first step; the bootloader then finds nothing to boot on the NVMe and falls through to the network. There is no undo:

    ```bash
    ssh sfcal@<node> "sudo dd if=/dev/zero of=/dev/nvme0n1 bs=1M count=1 conv=fsync && sudo reboot"
    ```

    Moving `start4.elf` away was not tried: Ubuntu's boot partition also holds a `start.elf`, which the bootloader may fall back to.

- **Address during the flash.** The bootloader and the flasher each ask DHCP for a lease, so the module's network needs DHCP, and the flasher's HTTP requests come from that lease, not from the node's own address. The node's address is fixed in its seed and only works on the network it belongs to: on 2026-12-18 the six were flashed with their ports on the `10.2.0.x` network, where their `10.2.60.x` addresses do not answer, and checked over IPv6 link-local from a host on that network (`ssh sfcal@fe80::...%<interface>`, the address made from the MAC). The ports were moved to `10.2.60.x` afterwards. That network gives DHCP leases and reaches the VM over TFTP and HTTP (both tried from the nodes), which is what a reflash from there needs; no flash has been run from it yet.

- **wil's CM5s.** `node05` and `node06` are CM5s with an NVMe, flashed to it the same way (`disk: /dev/nvme0n1`; the eMMC stays blank and the bootloader skips it). Two things in the playbook are there for them:
    - `dtparam=pciex1` in the flasher's `config.txt`. A CM5's PCIe is off in its device tree, and the firmware only turns it on for an OS it booted from NVMe.
    - `bcm2712-rpi-5-b.dtb` in every TFTP directory. The bootloader they came with (2024-09-23) refuses a directory without the Pi 5's device tree, then loads the CM5 one. Without the file the module asks for `config.txt`, `pieeprom.sig` and that name every 30 seconds and never boots.

    On a CM5 `sudo rpi-eeprom-config --edit` writes the EEPROM at once; it needs no `CM4_ENABLE_RPI_EEPROM_UPDATE`.

    **A CM5 flashed while on the 2024-09-23 bootloader loses its EEPROM settings at the first reboot unless they are written again.** On its first boot Ubuntu 26.04 updates the bootloader by itself (to 2025-12-08). It cannot read the old bootloader's settings (`vcgencmd` fails with `ioctl_set_msg failed`), so it writes the factory ones: `BOOT_ORDER=0xf461`, no network, no `TFTP_IP`. The old bootloader keeps running until the reboot. Before that reboot, write the settings again from a file that holds all of them:

    ```bash
    rpi-eeprom-config --config boot.conf --out /tmp/pieeprom-new.bin /usr/lib/firmware/raspberrypi/bootloader-2712/default/pieeprom-2025-12-08.bin
    sudo rpi-eeprom-update -d -f /tmp/pieeprom-new.bin
    ```

    After the reboot `vcgencmd bootloader_config` works and shows them, and later updates keep them. Both CM5s are on 2025-12-08 since 2026-12-17 (`node06` this way after its first flash, `node05` updated before it was ever flashed), and the reflash of 2026-12-18 left their settings alone. Their boot order was changed from `0xf2461` (eMMC first) to `0xf2416` that day, written the same way.

## Troubleshooting

- **Module loops without flashing** — `tcpdump -i any port 69` on the netboot VM; expect a request for `<short-serial>/config.txt`. No request: check `TFTP_IP` in EEPROM (`vcgencmd bootloader_config`) and that the NIC is the built-in ethernet (the bootloader netboots only on that). Request for the wrong dir: `cm5_hosts` serial doesn't match — the TFTP dir is the *last 8* hex digits.
- **Alpine boots but nothing happens** — check `http://10.3.20.60:8080/cm5/<full-serial>/apkovl.tar.gz` and `user-data` return 200, and that no `disabled` file exists for the serial. Console messages are prefixed `cm5-flash:`.
- **Flash is slow** — TFTP (kernel+initramfs, ~28 MB) is lockstep and slow by protocol; the big transfers ride HTTP. Total ~5–10 min is normal.
- **Ubuntu image URL 404s** — point releases displace the filename on cdimage.ubuntu.com (26.04.1 ~Aug 2026); bump `cm5_ubuntu_image_url`/`cm5_ubuntu_image_sha256`, or fetch the GA image from `old-releases.ubuntu.com`. The cached copy on the netboot VM keeps working regardless.
- **Never** place a `config.txt` or `pieeprom.*` at the TFTP root (`/var/lib/netbootxyz/config/menus/`) — the former would hijack every Pi on the VLAN, the latter would trigger silent EEPROM self-update on netbooting Pis.
