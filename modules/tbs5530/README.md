# tbs5530: driver for the TBS5530 USB TV tuner

TurboSight TBS5530 (USB id `734c:5530`): DVB-S/S2/S2X satellite through a Montage M88RS6060,
terrestrial and cable through a Sony CXD2878. The driver is not in mainline Linux; these
files come from TBS's kernel tree, <https://github.com/tbsdtv/linux_media>, branch `latest`,
commit `2ce787de9f6e` (GPL):

| File | From |
|---|---|
| `tbs5530.c`, `tbs5530.h` | `drivers/media/usb/dvb-usb/` |
| `cxd2878*.{c,h}`, `m88rs6060*.{c,h}`, `tbs_priv.h` | `drivers/media/dvb-frontends/` |

Changes made here so they build against an unmodified kernel 7.3:

- The TBS tree adds callbacks to the kernel's DVB core (`set_property`, `spi_read`,
  `spi_write`, `eeprom_read`, `eeprom_write`). The functions that use them are fenced with
  `#ifdef TBS_DVB_EXTENSIONS`, which is never defined. Effect: the terrestrial/cable part
  keeps one frequency range for all standards instead of adjusting it per standard.
  Satellite reception does not use these.
- `compat/media/dvb_math.h` forwards to `linux/int_log.h`; `compat/tbs_compat.h` maps two
  S2X code-rate names that only the TBS tree knows to `FEC_AUTO` (used in status reports).
- `Kbuild` builds three modules: `dvb-usb-tbs5530`, `cxd2878`, `m88rs6060`.

Kernel options needed (all modules): `DVB_CORE`, `DVB_USB`, `RC_CORE`
(`scripts/kernel-config-unbound.sh`). Firmware, from TBS's firmware package:
`dvb-usb-id5530.fw` and `dvb-demod-m88rs6060.fw` in `/lib/firmware/`.

Status: builds and loads. Not yet tested with the tuner attached.
