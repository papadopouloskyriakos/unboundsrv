# unbound: a Galaxy S21 Ultra as a Linux server

A Samsung Galaxy S21 Ultra 5G (**SM-G998B**, Exynos 2100, codename `p3s`) running Ubuntu 26.04 LTS
on a mainline 7.3 kernel, used the way one would use a Raspberry Pi: no Android, SSH in, Docker,
gigabit Ethernet through a USB-C dock, and a battery that doubles as a UPS.

<img src="docs/img/cooling-overview.jpg" alt="The phone standing on its edge with a heatsink and fan, connected to a USB-C dock" width="360"> <img src="docs/img/status-page-under-load.jpg" alt="The status page on the phone's screen during a soak test" width="360">

<img src="docs/img/status-page.svg" alt="The status page the phone shows on its own screen: temperatures, CPU, memory, battery, network and services" width="560">

*The status page on the phone's own screen, captured during a 30-minute full-load test (two
addresses replaced).*

**Start here: [docs/howto.md](docs/howto.md)**, the step-by-step guide from stock Android to a
running server, including what you lose, what can go wrong and what is not tested.

## Why

In December 2026 a Raspberry Pi 5 with 16 GB of RAM costs
[415.90 EUR at the German reseller BerryBase](https://www.berrybase.de/raspberry-pi-5-16gb-ram)
for the bare board, more than three times its launch price, because of the memory shortage. With
the official power supply (12.40 EUR) and a 256 GB microSD card (59.90 EUR) that is 488.20 EUR
before shipping, and still without a case, a cooler, a screen or a battery backup.

A used S21 Ultra already has all of that in one piece: 8 cores, 12 GB of RAM, 256 or 512 GB of
fast storage, Wi-Fi, a screen, and a battery that works as a UPS. Many sit in drawers because the
screen is cracked or Samsung's updates have ended. This project turns one into that server
instead of buying new hardware.

## What works

| | |
|---|---|
| Boot | stock bootloader, our `boot.img`, Ubuntu on `userdata` (456 GB) |
| CPU, RAM | 8 cores with frequency scaling, 12 GB |
| Network | Wi-Fi (BCM4389), USB3 host, about 940 Mbit/s wired through a dock |
| Bluetooth | BCM4389 over UART, BlueZ; classic and LE scan tested |
| Storage | UFS 3.1 at HS-Gear 3: about 740 MB/s read, 480 MB/s write, 130,000 random 4k reads per second |
| UWB | NXP SR100T: firmware loads, ranging session runs (`p3s-uwb`); no distance measured against a second device yet |
| Satellite TV tuner | TBS5530 over USB: driver builds and loads, Tvheadend runs in Docker; not yet tested with the tuner plugged in |
| Mobile modem | Shannon S5123: boots with the stock firmware and answers (`p3s-modem`, module `p3s-cpif`); registration, data, SMS and calls not tested yet (no SIM) |
| Clock | the power chip's real-time clock sets the time at boot, before any network |
| Thermal | 7 sensors, throttling from 70 C |
| Battery | held between 75 and 80 % |
| Safety nets | hardware watchdog (tested with a real kernel panic), thermal and network watchdog, clean power-off and reboot |
| Server | key-only SSH, automatic security updates, Docker, WireGuard, compressed swap |
| Screen and buttons | status page; buttons for pages, shutdown and reboot |

Not working under Linux: cameras, GPU acceleration, audio (so no calls), video output, suspend,
virtual machines (the bootloader keeps the hypervisor level, so no KVM; containers work).

## Contents

- `docs/howto.md`: the guide
- `patches/`: four kernel patches on top of the mainline port (USB3 host, thermal + cpufreq, hardware watchdog, real-time clock)
- `modules/p3s-poweroff/`: kernel module that makes power-off stay off
- `modules/p3s-cpif/`: Samsung's modem interface driver, ported as an out-of-tree module
- `modules/tbs5530/`: TBS's driver for the TBS5530 USB TV tuner, adapted to build against this kernel
- `scripts/build-rescue.sh`: kernel + rescue initramfs -> `boot.img`
- `scripts/build-rootfs.sh`: Ubuntu 26.04 arm64 root filesystem image
- `scripts/kernel-config-unbound.sh`: kernel options on top of the port's defconfig
- `scripts/phone/`: what runs on the phone (charge limit, watchdog, status screen, ...) and its `/etc` files
- `scripts/phone-ssh.sh`, `scripts/probe.sh`, `scripts/max77705-mailbox.py`: helpers

## Safety

Only `boot` and `userdata` are ever written. `EFS`, `SEC_EFS`, `CPEFS`, `BOOTLOADER`, `PARAM`,
`UP_PARAM` and `RADIO` are never written. Only the optional modem support reads two of them:
the calibration file from `EFS` (mounted read-only, copied once) and the modem firmware from
`RADIO`. No Samsung firmware is included; you extract it from
your own phone's firmware. You do this at your own risk: it wipes the phone, voids the warranty
and can brick the device.

## Credits and licence

Built on the mainline port by [omnipha](https://github.com/omnipha/linux-samsung-s21-exynos2100);
more credits at the end of the guide. Everything in this repository is licensed under
GPL-2.0-only (see `LICENSE`), as the kernel patches and the module derive from GPL-2.0 kernel code.
