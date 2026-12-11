#!/usr/bin/env bash
# Build the mainline rescue boot.img for the SM-G998B (p3s). Runs ON THE LAPTOP.
#
# Reuses the kernel tree, init and gadget scripts from
# omnipha/linux-samsung-s21-exynos2100, but replaces that repo's build.sh (which needs a dozen
# binaries from its author's machine) with a small initramfs: static BusyBox from Debian, a static
# Dropbear built here, the port's /init, and the UFS modules.
#
# Prerequisite: the kernel has been built once in $OUT/kbuild (Image dtbs modules).
# Usage: build-rescue.sh <authorized_keys file> [stock boot.img]
set -euo pipefail

BASE="${UNBOUND_BASE:-$HOME/unbound}"
SRC="${UNBOUND_SRC:-$BASE/src/omnipha-linux}"
RESCUE="$SRC/p3s-rescue"
OUT="${UNBOUND_OUT:-$BASE/out}"
KB="$OUT/kbuild"
W="$OUT/work"
DL="$BASE/dl"
AUTHKEYS="${1:?authorized_keys file required}"
STOCK_BOOT="${2:-}"
MAKE=(make -C "$SRC" O="$KB" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-)
export KBUILD_BUILD_USER=unbound KBUILD_BUILD_HOST=unbound

DROPBEAR_VER=2026.94
DROPBEAR_SHA256=e098034a843699200c8c977a991fff73159735bf795d5f72ef672c41a6b1ae81  # pinned by the port
DEBIAN=https://deb.debian.org/debian
AVBTOOL="${AVBTOOL:-$BASE/tools/avbtool}"  # AOSP external/avb avbtool.py
MKBOOTIMG="${MKBOOTIMG:-$BASE/tools/mkbootimg}"  # AOSP android-12 mkbootimg.py (Ubuntu's package lacks its gki module)

[ -s "$KB/vmlinux" ] || { echo "build the kernel first (Image dtbs modules in $KB)" >&2; exit 1; }
grep -q '^ssh-' "$AUTHKEYS" || { echo "$AUTHKEYS has no ssh public key" >&2; exit 1; }
mkdir -p "$DL"; rm -rf "$W"; mkdir -p "$W"

echo "== busybox-static (Debian trixie arm64, checksum from the signed-archive Packages index)"
curl -fsSL "$DEBIAN/dists/trixie/main/binary-arm64/Packages.xz" -o "$DL/Packages.xz"
read -r BB_PATH BB_SHA < <(xz -dc "$DL/Packages.xz" | awk '
  /^Package: /{p=($2=="busybox-static")} p&&/^Filename: /{f=$2} p&&/^SHA256: /{s=$2} p&&/^$/{if(f&&s){print f, s; exit}}')
[ -n "$BB_PATH" ] && [ -n "$BB_SHA" ]
BB_DEB="$DL/$(basename "$BB_PATH")"
[ -s "$BB_DEB" ] || curl -fsSL "$DEBIAN/$BB_PATH" -o "$BB_DEB"
echo "$BB_SHA  $BB_DEB" | sha256sum -c -
dpkg-deb -x "$BB_DEB" "$W/busybox"
BUSYBOX=""
for c in "$W/busybox/usr/bin/busybox" "$W/busybox/bin/busybox"; do [ -f "$c" ] && [ ! -L "$c" ] && BUSYBOX="$c" && break; done
file -b "$BUSYBOX" | grep -q 'ELF 64-bit.*aarch64.*statically linked' || { echo "busybox is not a static aarch64 ELF: $BUSYBOX" >&2; exit 1; }

echo "== dropbear $DROPBEAR_VER (static, public-key only)"
DB_TAR="$DL/dropbear-$DROPBEAR_VER.tar.bz2"
[ -s "$DB_TAR" ] || curl -fsSL "https://matt.ucc.asn.au/dropbear/releases/dropbear-$DROPBEAR_VER.tar.bz2" -o "$DB_TAR"
echo "$DROPBEAR_SHA256  $DB_TAR" | sha256sum -c -
mkdir "$W/dropbear"; tar -xf "$DB_TAR" -C "$W/dropbear" --strip-components=1
cp "$RESCUE/dropbear/localoptions.h" "$W/dropbear/localoptions.h"
( cd "$W/dropbear"
  ./configure --host=aarch64-linux-gnu --prefix=/usr --enable-static --disable-zlib --disable-utmp
  make -j"$(nproc)" PROGRAMS="dropbear dropbearkey" ) > "$W/dropbear-build.log" 2>&1 \
  || { tail -20 "$W/dropbear-build.log"; exit 1; }

echo "== rescue-menu-keys"
aarch64-linux-gnu-gcc -O2 -static -o "$W/rescue-menu-keys" "$RESCUE/src/rescue-menu-keys.c"

echo "== stage root"
R="$W/root"
mkdir -p "$R"/{bin,sbin,usr/bin,usr/sbin,usr/lib,lib/modules/p3s,lib/firmware,etc,root/.ssh,dev,proc,sys,tmp,run,newroot}
cp -a "$RESCUE/initramfs/." "$R/"
# The port's init loads the UFS modules only when the USB gadget bound. Booted on a dock or hub the
# controller is in host mode, there is no UDC, and the rootfs is never found. Load UFS always.
sed -i '/^if \[ "\${GADGET_STATUS}" = "0" \]; then$/{N;s/^.*\n\(    load_ufs_modules\)/if true; then  # unbound: UFS does not depend on the gadget\n\1/}' "$R/init"
grep -q '^if true; then  # unbound: UFS does not depend on the gadget$' "$R/init" || { echo "init: UFS gate patch did not apply" >&2; exit 1; }
rm -f "$R/etc/sudoers" "$R/etc/pam.d/sudo"; rm -rf "$R/etc/sudoers.d" "$R/etc/pam.d"
install -m755 "$BUSYBOX" "$R/bin/busybox"
for a in $(qemu-aarch64-static "$R/bin/busybox" --list); do
  [ -e "$R/bin/$a" ] || [ -e "$R/sbin/$a" ] || [ -e "$R/usr/bin/$a" ] || [ -e "$R/usr/sbin/$a" ] || ln -s busybox "$R/bin/$a"
done
install -m755 "$W/dropbear/dropbear" "$R/usr/sbin/dropbear"
install -m755 "$W/dropbear/dropbearkey" "$R/usr/bin/dropbearkey"
install -m755 "$W/rescue-menu-keys" "$R/usr/bin/rescue-menu-keys"
aarch64-linux-gnu-strip "$R/usr/sbin/dropbear" "$R/usr/bin/dropbearkey" "$R/usr/bin/rescue-menu-keys"
chmod 755 "$R/init" "$R"/usr/sbin/* "$R"/usr/bin/*
install -m600 "$AUTHKEYS" "$R/root/.ssh/authorized_keys"
for m in drivers/phy/samsung/phy-exynos-ufs.ko drivers/ufs/core/ufshcd-core.ko \
         drivers/ufs/host/ufshcd-pltfrm.ko drivers/ufs/host/ufs-exynos.ko; do
  install -m644 "$KB/$m" "$R/lib/modules/p3s/"
  aarch64-linux-gnu-strip --strip-debug "$R/lib/modules/p3s/$(basename "$m")"
done

# The r8152 driver is built in and asks for this file about 2 s into boot, before userdata is
# mounted, so a dock that is attached at boot only gets it from here. Optional: the adapter works
# without it. Taken from this machine's linux-firmware package.
for f in /lib/firmware/rtl_nic/rtl8153a-4.fw; do
  if [ -s "$f.zst" ]; then mkdir -p "$R/lib/firmware/rtl_nic"; zstd -dqf "$f.zst" -o "$R/lib/firmware/rtl_nic/$(basename "$f")"
  elif [ -s "$f" ]; then install -D -m644 "$f" "$R/lib/firmware/rtl_nic/$(basename "$f")"
  else echo "note: $f not on this machine; the dock's network adapter runs without it" >&2; fi
done

# Bluetooth: the driver is built in and asks for its patch file 0.6 s into boot. Samsung's file
# starts with one extra 11-byte record (4c fc 08 ...) that the mainline loader times out on; drop
# it. Optional: without the file there is no Bluetooth, everything else works.
BTFW="${WIFI_FW:-$BASE/firmware/stock/wifi-fw}/bcm4389C1_semco.hcd"
if [ -s "$BTFW" ]; then
  mkdir -p "$R/lib/firmware/brcm"
  if [ "$(head -c 3 "$BTFW" | od -An -tx1 | tr -d ' \n')" = 4cfc08 ]; then
    tail -c +12 "$BTFW" > "$R/lib/firmware/brcm/BCM.samsung,p3s.hcd"
  else
    cp "$BTFW" "$R/lib/firmware/brcm/BCM.samsung,p3s.hcd"
  fi
else echo "note: $BTFW not found; the image is built without Bluetooth firmware" >&2; fi

echo "== sanity: the image must be able to run its own /init"
[ "$(readlink "$R/bin/sh")" = busybox ] && [ -L "$R/bin/mount" ] && [ -L "$R/bin/ip" ] || { echo "busybox applet links missing" >&2; exit 1; }
qemu-aarch64-static "$R/bin/busybox" sh -n "$R/init"
for b in usr/sbin/dropbear usr/bin/dropbearkey usr/bin/rescue-menu-keys; do
  file -b "$R/$b" | grep -q 'aarch64.*statically linked' || { echo "$b is not static aarch64" >&2; exit 1; }
done
qemu-aarch64-static "$R/usr/sbin/dropbear" -V

echo "== initramfs (root-owned via gen_init_cpio)"
LIST="$W/cpio.list"
{
  ( cd "$R" && find . -mindepth 1 | LC_ALL=C sort ) | while IFS= read -r p; do
    p="${p#./}"; mode=$(stat -c %a "$R/$p")
    if   [ -L "$R/$p" ]; then echo "slink /$p $(readlink "$R/$p") 0777 0 0"
    elif [ -d "$R/$p" ]; then
      case "$p" in root|root/.ssh) mode=700;; tmp) mode=1777;; esac
      echo "dir /$p $mode 0 0"
    else echo "file /$p $R/$p $mode 0 0"; fi
  done
  echo "nod /dev/console 0600 0 0 c 5 1"
} > "$LIST"
"$KB/usr/gen_init_cpio" "$LIST" | gzip -9 -n > "$KB/initramfs.cpio.gz"
ls -l "$KB/initramfs.cpio.gz"

echo "== kernel Image with embedded initramfs"
"$SRC/scripts/config" --file "$KB/.config" --set-str INITRAMFS_SOURCE "initramfs.cpio.gz"
"${MAKE[@]}" olddefconfig > /dev/null
"${MAKE[@]}" -j"$(nproc)" Image dtbs > "$OUT/kernel-image.log" 2>&1 || { tail -20 "$OUT/kernel-image.log"; exit 1; }
IMAGE="$KB/arch/arm64/boot/Image"
[ "$(stat -c %s "$IMAGE")" -lt 29360128 ] || { echo "Image too large for the port's stated limit" >&2; exit 1; }

echo "== boot.img (Android header v3)"
OS_VERSION=11.0.0; OS_PATCH=2026-01; PSIZE=67108864
CMDLINE="androidboot.selinux=permissive loop.max_part=7"
if [ -n "$STOCK_BOOT" ]; then
  eval "$(python3 - "$STOCK_BOOT" <<'PY'
import os, shlex, struct, sys
d = open(sys.argv[1], "rb").read(4096)
magic, ksz, rsz, osv, hsz, r1, r2, r3, r4, hv = struct.unpack("<8s9I", d[:44])
assert magic == b"ANDROID!" and hv in (3, 4), (magic, hv)
print("OS_VERSION=%d.%d.%d" % ((osv >> 25) & 0x7f, (osv >> 18) & 0x7f, (osv >> 11) & 0x7f))
print("OS_PATCH=%04d-%02d" % (2000 + ((osv & 0x7ff) >> 4), osv & 0xf))
print("PSIZE=%d" % os.path.getsize(sys.argv[1]))
print("CMDLINE=" + shlex.quote(d[44:44 + 1536].split(b"\0", 1)[0].decode("ascii")))
print("echo stock boot header_version=%d" % hv)
PY
)"
fi
# Same layout the port tests: the initramfs is both built in and passed as the ramdisk.
"$MKBOOTIMG" --kernel "$IMAGE" --ramdisk "$KB/initramfs.cpio.gz" --cmdline "$CMDLINE" \
  --os_version "$OS_VERSION" --os_patch_level "$OS_PATCH" --header_version 3 -o "$OUT/boot.img"
"$AVBTOOL" add_hash_footer --image "$OUT/boot.img" --partition_size "$PSIZE" --partition_name boot \
  --algorithm NONE --salt "$(sha256sum "$OUT/boot.img" | cut -d' ' -f1)"
"$AVBTOOL" verify_image --image "$OUT/boot.img" > /dev/null
echo "os=$OS_VERSION/$OS_PATCH size=$PSIZE cmdline=$CMDLINE"
sha256sum "$OUT/boot.img" "$IMAGE" "$KB/initramfs.cpio.gz"
cat "$KB/include/config/kernel.release"
