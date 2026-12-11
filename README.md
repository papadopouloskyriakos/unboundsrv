# unbound: a Galaxy S21 Ultra as a Linux server

A Samsung Galaxy S21 Ultra 5G (**SM-G998B**, Exynos 2100, codename `p3s`) running Ubuntu 26.04 LTS
on a mainline 7.3 kernel, used the way one would use a Raspberry Pi: no Android, SSH in, Docker,
gigabit Ethernet through a USB-C dock, and a battery that doubles as a UPS.

**Start here: [docs/howto.md](docs/howto.md)**, the step-by-step guide from stock Android to a
running server, including what you lose, what can go wrong and what is not tested.

## Why

In late 2026 a Raspberry Pi 5 with 16 GB of RAM has a list price of
[385 US dollars for the bare board](https://www.cnx-software.com/2026/11/03/when-will-this-stop-the-raspberry-pi-5-16gb-sbc-now-sells-for-385/),
more than three times its launch price, because of the memory shortage. In Europe, with VAT,
that is around 400 EUR or more. Add a 512 GB NVMe drive with its adapter, a power supply, a case
and a battery backup, and a comparable small server comes to well over 500 EUR.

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
| Thermal | 7 sensors, throttling from 70 C |
| Battery | held between 75 and 80 % |
| Safety nets | hardware watchdog, thermal and network watchdog, clean power-off and reboot |
| Server | key-only SSH, automatic security updates, Docker, WireGuard, compressed swap |
| Backups | nightly archive of configuration and data, optionally sent to another machine |
| Screen and buttons | status page; buttons for pages, shutdown and reboot |

Not working under Linux: modem, cameras, GPU acceleration, audio, video output, suspend.

## Contents

- `docs/howto.md`: the guide
- `patches/`: three kernel patches on top of the mainline port (USB3 host, thermal + cpufreq, hardware watchdog)
- `modules/p3s-poweroff/`: kernel module that makes power-off stay off
- `scripts/build-rescue.sh`: kernel + rescue initramfs -> `boot.img`
- `scripts/build-rootfs.sh`: Ubuntu 26.04 arm64 root filesystem image
- `scripts/kernel-config-unbound.sh`: kernel options on top of the port's defconfig
- `scripts/phone/`: what runs on the phone (charge limit, watchdog, status screen, ...) and its `/etc` files
- `scripts/phone-ssh.sh`, `scripts/probe.sh`, `scripts/max77705-mailbox.py`: helpers

## Safety

Only `boot` and `userdata` are ever written. `EFS`, `SEC_EFS`, `CPEFS`, `BOOTLOADER`, `PARAM`,
`UP_PARAM` and `RADIO` are never touched. No Samsung firmware is included; you extract it from
your own phone's firmware. You do this at your own risk: it wipes the phone, voids the warranty
and can brick the device.

## Credits and licence

Built on the mainline port by [omnipha](https://github.com/omnipha/linux-samsung-s21-exynos2100);
more credits at the end of the guide. Everything in this repository is licensed under
GPL-2.0-only (see `LICENSE`), as the kernel patches and the module derive from GPL-2.0 kernel code.
