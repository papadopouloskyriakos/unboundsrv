# How to turn a Galaxy S21 Ultra into a Linux server

This guide takes a Samsung Galaxy S21 Ultra 5G (**SM-G998B**, the Exynos model) from stock Android
to a headless Ubuntu 26.04 LTS server on a mainline 7.3 kernel: SSH, Wi-Fi, gigabit Ethernet
through a USB-C dock, Docker, WireGuard, a charge limit, thermal throttling and two watchdogs.

Why bother: in December 2026 a Raspberry Pi 5 with 16 GB of RAM, its power supply and a 256 GB
microSD card cost about 490 EUR at a German reseller, before a case, a cooler or a battery
backup. A used S21 Ultra has all of it built in.

Everything here was done on one phone in December 2026. Where a step was not verified it says so.
Read the whole guide once before starting.

## 0. Before you start

### What you get

- 8 cores (1x X1, 3x A78, 4x A55), 12 GB RAM, 512 GB or 256 GB UFS storage, a built-in UPS (the battery)
- Ubuntu 26.04 LTS arm64, key-only SSH, automatic security updates
- Wi-Fi and Bluetooth (BCM4389), USB3 host, about 940 Mbit/s Ethernet through a USB-C dock
- A real-time clock: the time is right at boot without a network (after 13 hours powered off
  and unplugged it was about 1 s off)
- Optional and less tested: the phone's own modem (boots and answers; nothing tried with a SIM yet) and UWB (a ranging session runs; no distance measured yet)
- Docker, WireGuard, compressed swap
- The screen shows a status page; the buttons switch pages, shut down and reboot

### What you lose

- **Android and all data on the phone.** Unlocking the bootloader wipes it.
- **Warranty and Knox.** The Knox bit trips for good; Samsung Pay, Secure Folder and similar never work again, even back on stock.
- **Phone functions under Linux:** no calls (no audio), mobile data untested, no cameras, no GPU acceleration, no video output, no suspend, no virtual machines (see section 9).

### What can go wrong

- A wrong flash to the wrong partition can destroy the phone's radio calibration (`EFS`) for good.
  This guide only ever writes `boot` and `userdata`. Do not improvise.
- Lithium batteries do not like being at 100 % and hot for months. The charge limit and thermal
  throttling in this guide exist for that reason. Add a heatsink for sustained load: without one
  the SoC sits at about 90 C when all cores are busy.
- This is a hobby port on top of another hobby port. Nothing here is supported by Samsung, Ubuntu
  or the kernel community.
- Samsung ended updates for the S21 series in February 2026 (the January 2026 security patch was
  the last regular one). Ubuntu's packages keep getting security updates, and the kernel is built
  from this guide, so kernel updates are yours to build. The closed firmware the phone still runs
  (bootloader, Wi-Fi, Bluetooth, modem) stays at Samsung's last release and gets no more fixes.

### Which phone

| | |
|---|---|
| Works | **SM-G998B** (Exynos 2100, international), codename `p3s` |
| Does not work | SM-G998U/U1/W/N/0 (Snapdragon): different SoC, mostly locked bootloaders |
| Untested | S21 (`o1s`) and S21+ (`t2s`) with Exynos: same SoC, different board files |

The phone used here ran firmware `G998BXXSIHYK1` (Android 15, One UI 7). **Do not update to One
UI 8 first**: Samsung removed bootloader unlocking in it. Decline any OTA.

### Buying a phone for this

A used SM-G998B in good condition is not needed. What matters:

- **Firmware One UI 7 or older.** One UI 8 removed bootloader unlocking for good. A phone
  plugged into a PC answers `AT+DEVCONINFO` on its serial port (`/dev/ttyACM0`) with its firmware
  version, without the screen and without USB debugging (this is how the phone used here was
  identified).
- **No account lock** (the previous owner's Google or Samsung account removed) and not
  carrier-locked.
- **It boots and charges.**

A **cracked screen that still shows a picture and reacts to touch** is the bargain: every step
in this guide works, and the server does not need the screen afterwards. A worn battery is fine
too; the charge limit keeps it useful as a short backup supply.

A **dead screen** is a gamble. The screen is needed twice, both times in Android: to switch on
OEM unlocking, and after the unlock wipe to finish setup and go online once. Samsung itself
[documents](https://www.samsung.com/us/support/answer/ANS10002919/) using a USB-C hub with
HDMI, a mouse and a keyboard to operate a phone whose screen does not respond (Android 12 or
later), so the first of the two is covered on a phone that is already set up. For the second,
the first-time setup wizard right after the wipe, no report either way was found, and it was
**not tested here**. Download mode and recovery do not appear on an external monitor, but the
unlock in download mode uses only the volume keys.

A **bare mainboard** is not a starting point: the USB-C port, the buttons and the antennas are
separate parts, the board expects a battery, and none of it was tried.

### What you need

- A Linux PC, x86_64. Ubuntu 24.04 was used; about 40 GB free disk.
- A USB-C data cable.
- For Ethernet: a USB-C hub or dock with power pass-through and an RTL8153 or AX88179 network
  port. Used here: the PINE64 PinePhone Pro USB-C Docking Bar.
- A USB-C PD charger for the dock. With the charger already connected when the dock is plugged
  in or the phone starts, the PINE64 dock comes up as USB2 only (it does the same on a laptop);
  `p3s-usb3-recover` resets the dock's hub about 10 s later and it continues at USB3 (see Known
  problems). With another dock, plugging the dock in first and the charger second may help.
- An SSH key pair on the PC (`ssh-keygen -t ed25519`).

### Rules this guide follows

- Flash only `boot` and `userdata`. Never write `EFS`, `SEC_EFS`, `CPEFS`, `BOOTLOADER`, `PARAM`,
  `UP_PARAM`, `RADIO`. The optional modem support reads two of them and writes none: the
  calibration file from `EFS` (mounted read-only) and the firmware from `RADIO`.
- Never write your IMEI or serial number into an issue, a log you post, or a fork of this repo.
- Third-party repositories are untrusted. Read a script before you run it.

### Key combinations

| Goal | Action |
|---|---|
| Download mode | Power off, hold Vol Up + Vol Down, plug in the USB cable from the PC |
| Forced restart | Hold Vol Down + Power for about 7 s |
| Rescue shell | Press Vol Down during the 5 s menu our boot image shows |

## 1. Prepare the phone (in Android)

1. Remove your Google and Samsung accounts (Settings, Accounts). Skipping this can leave the phone
   asking for the old account after the wipe.
2. Settings, About phone, Software information: tap *Build number* seven times.
3. Settings, Developer options: switch on **OEM unlocking** and **USB debugging**.
   If *OEM unlocking* is missing, the phone must stay online with a SIM or Wi-Fi for up to seven
   days before it appears; it is also missing on carrier-locked and Snapdragon models.
4. Note the firmware version (Settings, About phone, Software information, *Baseband version* /
   *Build number*) and the region code (CSC). You need the same firmware in step 3.

## 2. Unlock the bootloader

This wipes the phone.

1. Power off. Hold Vol Up + Vol Down and plug in the USB cable.
2. On the warning screen, long-press **Vol Up** to open the unlock screen, then press Vol Up to
   confirm. The phone wipes itself and boots Android.
3. Go through the setup again **without adding any account**, connect to Wi-Fi once, re-enable
   Developer options and check that *OEM unlocking* is still on and greyed out. That confirms the
   unlock is permanent.

## 3. Set up the build machine

```sh
sudo apt install git build-essential bc bison flex libssl-dev libelf-dev device-tree-compiler \
  gcc-aarch64-linux-gnu qemu-user-static binfmt-support mmdebstrap e2fsprogs \
  heimdall-flash adb lz4 android-sdk-libsparse-utils python3 curl xz-utils zstd

mkdir -p ~/unbound/{src,tools,firmware/stock,backups,out}
git clone <this repository> ~/unbound/repo
cd ~/unbound/repo
cp scripts/build-rescue.sh scripts/build-rootfs.sh ~/unbound/
cp -r scripts/phone ~/unbound/phone
cp -r modules ~/unbound/modules
cp ~/.ssh/id_ed25519.pub ~/unbound/key.pub
```

Two tools are not usable from Ubuntu 24.04's packages (`mkbootimg` is broken there, `avbtool` is
not packaged). Take them from AOSP and put them, executable, at `~/unbound/tools/mkbootimg` and
`~/unbound/tools/avbtool`:

- `mkbootimg.py` with its `gki/` directory, from `platform/system/tools/mkbootimg` (branch `android12-release` was used)
- `avbtool.py`, from `platform/external/avb`

### Stock firmware

You need the stock firmware for **your** version and region. It is your way back to Android and
the source of the Wi-Fi firmware. It is Samsung's property: this repository does not contain it,
and you should not redistribute it.

Download it with a Samsung firmware downloader (this project used `samloader`; SamFw-style sites
also work) and check the version string matches the phone. From the `AP_...tar.md5` archive
extract and decompress the images:

```sh
cd ~/unbound/firmware/stock
tar -xf /path/to/AP_G998B....tar.md5 boot.img.lz4 vbmeta.img.lz4 recovery.img.lz4 \
    vendor_boot.img.lz4 dtbo.img.lz4 super.img.lz4
lz4 -d boot.img.lz4 boot.img            # repeat for the others you want to keep
sha256sum *.img > SHA256SUMS
```

### Wi-Fi firmware

The Wi-Fi chip needs Samsung's firmware files from the `vendor` partition (`/vendor/etc/wifi/`).
How to get them:

- **From the firmware archive** (the way used here): decompress `super.img.lz4`, convert it with
  `simg2img`, split it with `lpunpack` (from AOSP, or any "lpunpack" build you trust), mount
  `vendor.img` read-only (it is ext4) and copy `etc/wifi/*` to `~/unbound/firmware/stock/wifi-fw/`.
- **A shortcut worth one minute, not tested here:** while the phone still runs Android,
  `adb pull /vendor/etc/wifi ~/unbound/firmware/stock/wifi-fw`. If Android refuses read access,
  use the way above.

The build needs these three files in that directory (names as Samsung ships them):
`bcmdhd_sta.bin_c1`, `nvram.txt_ES40_semco_c1`, `bcmdhd_clm.blob`. They fit the `BCM4389` C1 chip
with a Semco module, which is what this phone has. If Wi-Fi fails with `FW failed to initialize`,
your phone has another variant; the build copies all variants to `/lib/firmware/brcm-p3s/` so you
can try them (the `_c0` pair, or a Murata `nvram`).

Bluetooth uses `bcm4389C1_semco.hcd` from the same directory. Samsung's file starts with one
11-byte record that the mainline loader chokes on (it then logs `Patch command fc4c failed`);
`build-rescue.sh` removes it and puts the result into the boot image as
`brcm/BCM.samsung,p3s.hcd`, because the driver asks for it 0.6 s into boot. Without the file
everything except Bluetooth works.

### UWB firmware (optional)

The UWB chip (NXP SR100T) needs Samsung's firmware at every power-up. From the same mounted
`vendor.img`, copy `firmware/uwb/libsr100t_prod_fw.bin` and `etc/libuwb-nxp.conf` to
`~/unbound/firmware/stock/uwb-fw/`. Skip this and everything else still works.

### TV tuner firmware (optional)

For a TBS5530 USB tuner, download TBS's firmware package and keep two files from it:

```sh
mkdir -p ~/unbound/firmware/tbs && cd ~/unbound/firmware/tbs
curl -LO https://www.tbsdtv.com/download/document/linux/tbs-tuner-firmwares_v1.0.tar.bz2
tar -xjf tbs-tuner-firmwares_v1.0.tar.bz2 ./dvb-usb-id5530.fw ./dvb-demod-m88rs6060.fw
```

## 4. Build the kernel and the boot image

The kernel is the mainline port by omnipha, pinned to the commit this guide was tested with, plus
four patches from this repository.

```sh
cd ~/unbound/src
git clone https://github.com/omnipha/linux-samsung-s21-exynos2100.git omnipha-linux
cd omnipha-linux
git checkout 352f6637c
for p in ~/unbound/repo/patches/000*.patch; do git apply "$p"; done
```

| Patch | What it adds |
|---|---|
| `0001` | USB3 (SuperSpeed) host, re-initialising the PHY when the plug is flipped, DisplayPort alt-mode entry for docks that hide their hub until then |
| `0002` | Temperature sensors and CPU frequency scaling through the SoC's power-management firmware. Without it the phone has **no thermal throttling at all** |
| `0003` | The SoC's hardware watchdog |
| `0004` | The real-time clock in the power chip (S2MPS23, through the power-management firmware), and a bit-banged SPI bus for the UWB chip |

Configure and build (about 10 minutes on a fast machine):

```sh
KB=~/unbound/out/kbuild
M="make -C $HOME/unbound/src/omnipha-linux O=$KB ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-"
$M p3s_rescue_defconfig
~/unbound/repo/scripts/kernel-config-unbound.sh ~/unbound/src/omnipha-linux $KB
$M olddefconfig
$M -j"$(nproc)" Image dtbs modules
```

Then the boot image. It contains the kernel, the device tree and a small rescue system (BusyBox,
an SSH server that accepts only your key, and the tool that writes the root filesystem):

```sh
cd ~/unbound
./build-rescue.sh key.pub firmware/stock/boot.img
sha256sum out/boot.img
```

`build-rescue.sh` downloads BusyBox (from Debian, checksum-verified) and Dropbear (pinned
checksum) and takes the rescue scripts from the kernel repository's `p3s-rescue/` directory. Those
scripts come from a third party: skim them before building.

## 5. Build the Ubuntu image

```sh
cd ~/unbound
cat > wifi.conf <<'EOF'        # optional: join this network on first boot
SSID=your-network
PSK=your-password
EOF
chmod 600 wifi.conf
sudo WIFI_CONF=$PWD/wifi.conf ./build-rootfs.sh key.pub
```

About 20 minutes (the arm64 packages are installed under emulation). The result is
`out/ubuntu-root.img`, 6 GB, and its SHA-256 on the last line. Useful settings, as environment
variables after `sudo`:

| Variable | Default | Meaning |
|---|---|---|
| `PHONE_HOSTNAME` | `unbound` | host name |
| `PHONE_USER` | `unbound` | login user (sudo without password, your key) |
| `PHONE_EXTRA_USERS` | none | more users of the same kind |
| `WIFI_CONF` | none | file with `SSID=` and `PSK=` lines |
| `SUITE` | `resolute` | Ubuntu release (`noble` for 24.04) |

Without `WIFI_CONF` the image has no Wi-Fi profile; you then need the USB link or Ethernet for the
first login.

## 6. Back up, then flash

### Back up first

In download mode (power off, hold both volume keys, plug in):

```sh
heimdall print-pit > ~/unbound/backups/pit.txt
heimdall download-pit --output ~/unbound/backups/p3s.pit
```

Keep the stock `boot.img` and its checksum from step 3; that is your backup of the only firmware
partition this guide overwrites. `userdata` holds nothing after the unlock wipe.

### Flash the boot image

Still in download mode:

```sh
heimdall flash --BOOT ~/unbound/out/boot.img
```

Heimdall ends with "Failed to receive reboot confirmation"; the flash is still good. If the phone
does not restart, hold Vol Down + Power for 7 s. **Keep the phone plugged into the PC.**

The screen shows kernel messages and then a 5 s menu. With nothing on `userdata` yet, it stays in
the rescue shell by itself.

### Reach the rescue shell

The phone appears on the PC as a USB network card (`enx...`). Give the PC side an address and log in:

```sh
ip -br link | grep enx                       # find the interface
sudo ip addr add 172.16.42.1/24 dev enxXXXXXXXXXXXX
ssh root@172.16.42.2                         # your key from key.pub
```

Check that storage is there before writing to it:

```sh
ls -l /dev/block/by-name/userdata            # must exist
```

### Write the Ubuntu image

From the PC, with the size and checksum of your image:

```sh
cd ~/unbound/out
BYTES=$(stat -c %s ubuntu-root.img); SUM=$(sha256sum ubuntu-root.img | cut -d' ' -f1)
gzip -1 -c ubuntu-root.img | ssh root@172.16.42.2 "gzip -dc | p3s-flash-rootfs - $BYTES $SUM"
```

`p3s-flash-rootfs` writes only to the partition named `userdata`, refuses anything else, checks
the checksum of what it received and reads the partition back. It must end with
`OK: flashed /dev/sda34 ...`. This took about five minutes.

### First boot

Restart with Vol Down + Power (7 s) and leave the menu alone. The first boot generates SSH host
keys and grows the filesystem to the whole partition. After about a minute:

```sh
ssh unbound@172.16.42.2          # over USB, or the Wi-Fi address shown on the phone's screen
```

A caution from experience: a phone that hangs while attached to a PC's USB port as a network
gadget stalled that PC's USB controller (and with it Bluetooth) until the phone was unplugged. If
anything on the PC misbehaves during these steps, unplug the phone first.

## 7. After the first boot

```sh
systemctl is-system-running        # "running"
systemctl --failed                 # empty
sudo p3s-status-screen once        # the status page, as text
sudo p3s-charge-limit status
```

- **Wi-Fi later:** `sudo nmcli device wifi connect <ssid> password <password>`.
- **Ethernet:** plug in the dock; the wired connection is preferred automatically.
  `lsusb -t` should show the dock's hub and network adapter at `5000M`.
- **WireGuard:** `sudo p3s-wg-setup` creates the server (`wg0`, 10.77.0.1/24, UDP 51820) and one
  client file, `/etc/wireguard/clients/client1.conf`. Replace `ENDPOINT` in it with your public
  address and forward the UDP port on your router.
- **Docker** is installed and enabled: `sudo docker run --rm hello-world`. Docker stops the
  containers itself at shutdown (`live-restore` is off in `/etc/docker/daemon.json`). With it
  on, a container that is slow to exit (Tvheadend was one) was still running at the very end of
  a reboot, and the phone hung until the hardware watchdog reset it, about 90 s later.
- **Backups:** none are configured. This project gets the hardware working and stops at a
  stock Ubuntu server; back it up the way you back up any other Ubuntu machine.
- **Firewall:** none is configured. Add one (nftables is installed) before exposing the phone to
  networks you do not trust.

### What runs on the phone

| Piece | What it does | Settings |
|---|---|---|
| `p3s-charge-limit` | Holds the battery between 75 and 80 % by lowering the charger's float voltage | `/etc/default/p3s-charge-limit` |
| Thermal throttling | Kernel slows the CPUs from 70 C; powers off at 110 C | device tree (patch `0002`) |
| `p3s-watchdog` | Warns at 95 C, powers off after 90 s at 102 C; restarts networking after 5 min without the gateway, reboots after 30 min | `/etc/default/p3s-watchdog` |
| Hardware watchdog | Resets the phone if the kernel or systemd hangs for 30 s (tested with a deliberate kernel panic: back on the network 69 s later) | `/etc/systemd/system.conf.d/10-p3s-watchdog.conf` |
| `p3s_poweroff` module | Makes power-off stay off (see Known problems for why it is needed) | `/etc/modprobe.d/p3s-poweroff.conf` |
| `p3s-status-screen` | Status page on the display, screen off after 5 min, button handling | `/etc/default/p3s-status-screen` |
| `p3s-usbc-recover` | At boot: brings the dock and full charging back after a charger-triggered start (see Known problems) | |
| `p3s-usb3-recover` | When the dock appears at USB2 only: resets its hub so it comes back at USB3 (see Known problems) | `/etc/default/p3s-usb3-recover` |
| `p3s-modem` + module `p3s_cpif` | The phone's own modem; installed, not enabled (see "Mobile modem") | `/etc/default/p3s-modem` |
| `p3s-uwb` | UWB firmware load and ranging (see "UWB ranging") | |
| `p3s-soak [minutes]` | Load test: all cores plus disk writes, logs temperatures | |

### UWB ranging

`sudo p3s-uwb info` loads the firmware into the UWB chip (about 30 s), replays the phone's own
configuration and calibration and prints what the chip reports. `sudo p3s-uwb range` runs a
FiRa two-way ranging session (DS-TWR, static STS, channel 9) and prints one line per round.
There is no kernel driver: the tool drives the chip over a bit-banged SPI bus and three GPIO
lines, which is why the firmware load is slow.

Tested so far: firmware download, configuration, and a session that transmits and reports
"no reply heard" with no partner in range. **Not tested: an actual distance to a second
device.** The partner must run the same FiRa settings (see `p3s-uwb range --help`).
UWB is a radio; check what your country allows before changing the channel.

### Mobile modem

The phone's own modem runs under this kernel. Three pieces are needed:

1. The kernel module `p3s_cpif` (`modules/p3s-cpif/`, a port of Samsung's modem interface
   driver; built into the image with the other modules).
2. The userspace stack [s21-modem](https://github.com/PhialsBasement/s21-modem) (third party,
   GPL): `sudo apt update && sudo apt install git`, then
   `sudo git clone https://github.com/PhialsBasement/s21-modem /opt/s21-modem`. Read it
   before you run it. Only its `src/` scripts are used; its OpenRC services are replaced by
   `p3s-modem.service`.
3. A copy of the modem's calibration file: `sudo p3s-modem nv-copy`. It mounts the `efs`
   partition read-only, copies `nv_data.bin` to `/var/lib/p3s-modem/` and unmounts it. The
   file holds the phone's identity; keep it on the phone. Nothing is ever written to `efs`,
   and the modem firmware is read from the `radio` partition, never written.

Then `sudo systemctl enable --now p3s-modem` and `sudo p3s-modem status`.

Tested so far: the modem boots with the stock firmware (about 2 s), stays online, answers
version and network queries, can be restarted, and comes up through the service after a
reboot. **Not tested: anything that needs a SIM** (registration, mobile data, SMS, calls).
The stack was written against one Australian carrier; others may need changes, calls need
audio, which this kernel does not have, and emergency calls are not supported.

### Satellite TV tuner (TBS5530)

The phone cannot show video itself (no video output, no audio), but it can receive channels
from a USB tuner and serve them to the home network, like an IPTV provider. Players: a TV
app, Kodi, VLC.

- Driver: `modules/tbs5530/` (TBS's own driver, three modules; see its README) on top of the
  kernel's DVB support, which `kernel-config-unbound.sh` builds as modules. It loads by
  itself when the tuner is plugged in and needs the two firmware files from step 3.
- `/etc/udev/rules.d/70-p3s-dvb.rules` lets a container open the tuner.
- Server: Tvheadend in Docker.

```sh
sudo mkdir -p /srv/tvheadend/config /srv/tvheadend/recordings
sudo chown -R 1000:1000 /srv/tvheadend
sudo docker run -d --name tvheadend --restart unless-stopped --network host \
  -e PUID=1000 -e PGID=1000 -e TZ=Etc/UTC \
  -v /srv/tvheadend/config:/config -v /srv/tvheadend/recordings:/recordings \
  -v /dev/dvb:/dev/dvb --device-cgroup-rule='c 212:* rmw' \
  lscr.io/linuxserver/tvheadend:latest
```

Set `TZ` to your own time zone. Then open `http://<phone>:9981` and follow its wizard; **set an administrator password
there**, until then anyone on the network can change the settings. Power the tuner from its
own adapter, not from the dock.

Tested so far: the driver builds and loads, Tvheadend starts, its web page answers, and it
comes back after a reboot (45 s, tuner modules loaded).
**Not tested: the tuner itself** (recognition, firmware load, a channel scan, a stream).
One tuner receives one transponder at a time.

### Buttons

| Button | Action |
|---|---|
| Power, short | Screen on / off |
| Power, held 3 s | Clean shutdown (countdown on screen, release to cancel) |
| Vol Up / Vol Down | Next / previous page |
| Both volume keys, held 3 s | Clean reboot |

To switch the phone off and keep it off, unplug it first, then hold the power key.

## 8. Recovery

- **Rescue shell:** press Vol Down in the 5 s boot menu while plugged into the PC, then
  `ssh root@172.16.42.2`. `userdata` is not mounted there; `mount /dev/sda34 /mnt` to repair
  files. The rescue shell has its own SSH host key, so use a separate `known_hosts` entry.
- **Download mode from Linux:** `sudo systemctl reboot --reboot-argument=download`.
- **New kernel without download mode:** from the running system,
  `sudo dd if=boot.img of=/dev/disk/by-partlabel/boot bs=4M conv=fsync`, compare
  `sha256sum` of the partition's first bytes with the image, reboot. Keep the previous image.
- **Back to Android:** download mode, `heimdall flash --BOOT firmware/stock/boot.img`, then a
  factory reset from stock recovery (hold Vol Up + Power with the cable plugged in), because
  `userdata` no longer holds Android data. Not exercised on this project.

## 9. Known problems and things not tested

- **Power-off.** The bootloader leaves two "restart after power loss" features of the power chip
  on; without the `p3s_poweroff` module every power-off turns into a restart. With it, a
  powered-off phone stays off while it is unplugged.
- **Plugging in power starts the phone.** A powered-off phone boots as soon as a charger or a
  powered dock is connected; that is the bootloader's doing. It is kept on purpose: a server
  that shut down on an empty battery comes back by itself when power returns. The consequence
  is that the phone cannot be kept off while it is on power: a power-off with the charger still
  attached ends in a restart.
  After such a charger-triggered start the bootloader leaves the USB-C controller reporting
  "nothing attached": no dock devices, no wired network, charging at 500 mA.
  `p3s-usbc-recover` (a boot-time service) detects that, resets the controller and restores
  the charger limits; tested three times by powering off on the dock.
- **Screen.** Something switches the display's refresh trigger off about 17 s into boot. The
  status screen service switches it back on. Without that service the screen looks frozen.
- **Chargers and USB3.** When the dock's charger powers the dock before the phone is its host
  (dock plugged in with the charger connected, or a charger-triggered start), the PINE64 dock
  offers only its USB2 hub: about 300 Mbit/s over the wire. The same dock does that on a PC.
  Nothing on the USB-C side brings USB3 back while the charger keeps the hub powered (tried:
  re-attach, power and data role swaps, DisplayPort alt mode, a USB2 bus reset). A reset of the
  hub chip does: `p3s-usb3-recover`, started by udev when the dock's hub appears, waits 10 s
  and, if the hub is still at 480 Mbit/s, sends it the vendor reset request that fwupd uses
  for Genesys hubs. The dock drops off for about 5 s and comes back at 5000 Mbit/s
  (3 of 3 tests; 961 / 903 Mbit/s measured afterwards). Once, in manual testing, the phone's USB
  host controller stopped ("Host System Error") while the dock re-enumerated; the script then
  restarts the controller and resets the hub again. Logs: `journalctl -u p3s-usb3-recover`.
- **Thunderbolt docks.** A Dell WD22TB4 keeps its USB hub hidden until the host enters
  DisplayPort alt mode. Patch `0001` does that automatically; it was not retested end to end.
- **Storage runs one gear below stock** (HS-Gear 3; the stock kernel uses Gear 4). The port
  limits it without saying why; it was left alone. Measured at Gear 3: about 740 MB/s read,
  480 MB/s write.
- **Bluetooth uses the chip's default address**, so two of these phones in one place would
  clash. Only scanning was tested, no pairing or audio.
- **CPU idle states are off**, so idle power is higher than it could be: the cores only pause,
  never power down, and the timer tick runs on every core. At idle the chip sensors read
  about 46-54 C and the phone feels warm; that is expected, not a fault.
- **The maximum CPU frequencies are capped** at 2.08 GHz (big and mid cores); the vendor kernel
  only goes higher with a current monitor this port does not have.
- **No virtual machines.** The bootloader starts the kernel at EL1 (boot log: "CPU: All CPU(s)
  started at EL1") and keeps the hypervisor level, EL2, for itself; the device tree reserves
  memory for its `el2_code`. KVM cannot work, whatever the kernel configuration, so no Proxmox
  VMs or similar; Proxmox VE's arm64 port also expects UEFI and ACPI, which this phone does not
  have. Containers (Docker) work.
- **Soak test, 30 minutes at full load (all cores plus disk writes):**

  | | Without cooling | Heatsink + fan, run 1: lying screen-down on a desk, battery charging | Run 2: standing on its edge, battery at rest | Run 3: same as run 2, a few hours later | Run 4: final place, in a small closed network rack | Run 5: same place, a day later |
  |---|---|---|---|---|---|---|
  | Chip temperature, average / peak | 89 C / 92 C | 83 C / 88 C, still rising | 78 C / 79 C, flat | 83 C / 98 C, still rising | 86 C / 87 C, flat | 91 C / 93 C, flat |
  | CPU clock average, little / mid / big | 1.07 / 1.10 / 0.85 GHz | 1.15 / 1.59 / 1.09 GHz | 1.44 / 1.44 / 1.34 GHz | 1.06 / 1.59 / 1.05 GHz | 1.21 / 1.06 / 1.02 GHz | 0.46 / 1.14 / 0.76 GHz |
  | Idle temperature | 46-54 C | 39-42 C | 38-41 C | 42 C | 55-59 C | 60-61 C |

  Throttling starts at 70 C in all runs, so the cooler shows up mostly as higher clocks under
  load. Lying screen-down on a desk traps the heat on the front; standing on the edge without
  buttons leaves both faces in free air. But runs 2 and 3 were set up the same way and still
  differ a lot: the kernel's step-wise throttling backs off one step on every small dip in the
  sensor reading, so it does not reliably hold the hottest CPU cluster (mid) down. In run 2 all
  three clusters were slowed about evenly and the chip stayed at 79 C; in run 3 the mid
  cluster stayed near full speed, the others were cut to 0.6 GHz, and the mid sensor reached
  98 C. **So under sustained full load this kernel can let the chip reach the high 90s;** the
  thermal watchdog (warning at 95 C, power-off after 90 s at 102 C) and the kernel's 110 C
  cut-off are the safety net.

  Run 4 is the phone's final place: a small closed rack shared with servers, switches and
  firewalls, fan running. The warmer air costs about a fifth of the total clock against run 2
  and adds 15-20 C at idle; the temperature stayed flat at 86-87 C for the whole run, with
  8 C left to the watchdog's warning.

  Run 5 repeated run 4 in the same place a day later, in the afternoon, with other containers
  running on the phone (about two cores' worth of extra load). It ran 5 C hotter on a third
  less total clock (the little cores were cut to 0.4-0.5 GHz) and left only 2 C to the
  watchdog's warning; again flat from minute 5. All cores were fully busy in both runs, so
  the difference is in how easily the heat gets out: warmer rack air or less airflow are the
  likely causes, neither checked yet.

  Raising the throttle point from 70 C makes it worse: at 85 C the chip reached 96 C within
  six minutes, at 80 C 97 C within three minutes (both tests stopped there), and at 75 C it
  settled at 86-89 C with less total clock than at 70 C.

  Used: a 100 x 69 x 36 mm aluminium heatsink on a thermal pad (ARCTIC TP-3) at the USB-C end
  of the back, held by two reusable strap ties, and a Noctua NF-A8 5V fan on the fins, powered
  from the dock. It reaches up to the camera bump. Under load the screen is hottest at the
  height of the camera bump, so the chip sits up there, above the heatsink; the flat back
  glass beside the bump is not covered yet; a second, smaller heatsink for it is here but not fitted yet.
  A 24-hour run is not done yet.

  | Test setup | From above | Status page during a soak |
  |---|---|---|
  | ![Phone on its edge with heatsink, fan and dock](img/cooling-overview.jpg) | ![Pad, heatsink and fan on the phone's back](img/cooling-mount.jpg) | ![Status page on the phone's screen under load](img/status-page-under-load.jpg) |
- **Not tested:** WireGuard from outside the home network, a flat battery followed by power
  returning, months of uptime, a UWB
  distance against a second device, and everything on the modem that needs a SIM.

## 10. Credits

- Mainline kernel port and rescue system: [omnipha/linux-samsung-s21-exynos2100](https://github.com/omnipha/linux-samsung-s21-exynos2100)
- Register values and sequences were read from Samsung's GPL kernel source for the Exynos 2100
  (5.4 vendor tree).
- Flashing notes from the postmarketOS ports for the S21 family:
  [andersabra/samsung-p3s-postmarket-port](https://github.com/andersabra/samsung-p3s-postmarket-port),
  [SalaniLeo/postmarketos-s21plus](https://github.com/SalaniLeo/postmarketos-s21plus)
- [Heimdall](https://github.com/Benjamin-Dobell/Heimdall) for download-mode flashing
