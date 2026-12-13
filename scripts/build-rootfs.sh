#!/usr/bin/env bash
# Build the Ubuntu 26.04 LTS (resolute) arm64 root filesystem image for the phone. Runs ON THE LAPTOP,
# as root (mmdebstrap + mkfs need real ownership):  sudo ./build-rootfs.sh <authorized_keys>
#
# Output: $OUT/ubuntu-root.img  (ext4, label p3s-root, which the rescue init looks for on userdata)
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }

OWNER="${SUDO_USER:?run with sudo from your own user, not from a root shell}"
BASE="${UNBOUND_BASE:-/home/$OWNER/unbound}"
SRC="${UNBOUND_SRC:-$BASE/src/omnipha-linux}"
RESCUE="$SRC/p3s-rescue"
OUT="${UNBOUND_OUT:-$BASE/out}"
PHONE_FILES="${PHONE_FILES:-$BASE/phone}"   # copy of scripts/phone/ from the repo
EXTRA_MODULES="${EXTRA_MODULES:-$BASE/modules}"   # copy of modules/ from the repo
KB="$OUT/kbuild"
AUTHKEYS="${1:?authorized_keys file required}"
SUITE="${SUITE:-resolute}"   # Ubuntu 26.04 LTS; SUITE=noble for 24.04
MIRROR=http://ports.ubuntu.com/ubuntu-ports
IMG="$OUT/ubuntu-root.img"
IMG_SIZE="${IMG_SIZE:-6G}"
R="$OUT/rootfs"
HOSTNAME_="${PHONE_HOSTNAME:-unbound}"
USER_="${PHONE_USER:-unbound}"
EXTRA_USERS="${PHONE_EXTRA_USERS-}"   # more sudo users with the same key, space separated

grep -q '^ssh-' "$AUTHKEYS"
[ -s "$KB/include/config/kernel.release" ]
KREL=$(cat "$KB/include/config/kernel.release")
rm -rf "$R"; rm -f "$IMG"

echo "== mmdebstrap $SUITE arm64"
mmdebstrap --arch=arm64 --variant=minbase --components=main,universe \
  --include=systemd-sysv,systemd-resolved,systemd-timesyncd,udev,dbus,kmod,openssh-server,sudo,\
network-manager,wpasupplicant,iw,wireless-regdb,iproute2,iputils-ping,netbase,ca-certificates,\
e2fsprogs,util-linux,procps,less,nano,vim-tiny,curl,htop,usbutils,pciutils,ethtool,lsb-release,\
locales,tzdata,apt-utils,unattended-upgrades,busybox-static,python3,python3-libgpiod,bluez,\
docker.io,iptables,nftables,apparmor,wireguard-tools,systemd-zram-generator,uhubctl \
  "$SUITE" "$R" \
  "deb $MIRROR $SUITE main universe" \
  "deb $MIRROR $SUITE-updates main universe" \
  "deb $MIRROR $SUITE-security main universe"

echo "== identity, users, ssh"
echo "$HOSTNAME_" > "$R/etc/hostname"
printf '127.0.0.1 localhost\n127.0.1.1 %s\n::1 localhost ip6-localhost ip6-loopback\n' "$HOSTNAME_" > "$R/etc/hosts"
echo 'LABEL=p3s-root / ext4 defaults,noatime,errors=remount-ro 0 1' > "$R/etc/fstab"
chroot "$R" useradd -m -s /bin/bash -G sudo "$USER_"
chroot "$R" passwd -l root > /dev/null
chroot "$R" passwd -l "$USER_" > /dev/null
echo "$USER_ ALL=(ALL) NOPASSWD:ALL" > "$R/etc/sudoers.d/90-$USER_"; chmod 440 "$R/etc/sudoers.d/90-$USER_"
for h in "$R/root" "$R/home/$USER_"; do
  install -d -m700 "$h/.ssh"; install -m600 "$AUTHKEYS" "$h/.ssh/authorized_keys"
done
chroot "$R" chown -R "$USER_:$USER_" "/home/$USER_/.ssh"
for u in $EXTRA_USERS; do
  chroot "$R" useradd -m -s /bin/bash -G sudo "$u"
  chroot "$R" passwd -l "$u" > /dev/null
  echo "$u ALL=(ALL) NOPASSWD:ALL" > "$R/etc/sudoers.d/90-$u"; chmod 440 "$R/etc/sudoers.d/90-$u"
  install -d -m700 "$R/home/$u/.ssh"; install -m600 "$AUTHKEYS" "$R/home/$u/.ssh/authorized_keys"
  chroot "$R" chown -R "$u:$u" "/home/$u/.ssh"
done
# sshd settings come from scripts/phone/rootfs/ (key-only, no root login), installed further down
rm -f "$R"/etc/ssh/ssh_host_*   # regenerated on first boot, not shared via the image
cat > "$R/etc/systemd/system/ssh-hostkeys.service" <<'EOF'
[Unit]
Description=Generate SSH host keys on first boot
# DefaultDependencies=no: with the defaults this unit is ordered after sockets.target, which
# makes a cycle with Before=ssh.socket; systemd then drops this unit and sshd has no keys.
DefaultDependencies=no
After=local-fs.target
Before=sockets.target ssh.socket ssh.service
ConditionPathExists=!/etc/ssh/ssh_host_ed25519_key
[Service]
Type=oneshot
ExecStart=/usr/bin/ssh-keygen -A
[Install]
WantedBy=sysinit.target
EOF

echo "== kernel modules $KREL"
# build-rescue.sh builds only what the boot image needs; make sure the full module set exists
make -s -j"$(nproc)" -C "$SRC" O="$KB" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules > /dev/null
make -s -C "$SRC" O="$KB" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
  INSTALL_MOD_PATH="$R/usr" INSTALL_MOD_STRIP=1 modules_install > /dev/null
rm -f "$R/usr/lib/modules/$KREL/build" "$R/usr/lib/modules/$KREL/source"
# out-of-tree modules from the repo's modules/ (copy: $EXTRA_MODULES), e.g. p3s-poweroff
for m in "$EXTRA_MODULES"/*/; do
  [ -f "$m/Makefile" ] || continue
  mb="$(mktemp -d)"; cp -r "$m"/. "$mb/"
  make -s -C "$SRC" O="$KB" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$mb" modules > /dev/null
  for ko in "$mb"/*.ko; do
    aarch64-linux-gnu-strip --strip-debug "$ko"
    install -D -m644 "$ko" "$R/usr/lib/modules/$KREL/extra/$(basename "$ko")"
  done
  rm -rf "$mb"
done
depmod -b "$R/usr" "$KREL"
chown -R "$OWNER:" "$KB" 2>/dev/null || true

echo "== phone helpers from the port (USB gadget network, PCIe/Wi-Fi bring-up, flashing)"
for f in p3s-gadget.sh p3s-pcie.sh; do install -m644 "$RESCUE/initramfs/usr/lib/$f" "$R/usr/lib/$f"; done
for f in p3s-gadget-init p3s-pcie-init p3s-blockmap p3s-find-userdata p3s-flash-boot p3s-flash-rootfs p3s-reboot-recovery; do
  install -m755 "$RESCUE/initramfs/usr/sbin/$f" "$R/usr/sbin/$f"
done
install -m755 "$RESCUE/scripts/p3s-wlan-try.sh" "$R/usr/sbin/p3s-wlan-try"
install -D -m644 "$RESCUE/initramfs/etc/systemd/network/10-gadget.link" "$R/etc/systemd/network/10-gadget.link"
cat > "$R/etc/systemd/system/p3s-gadget.service" <<'EOF'
[Unit]
Description=USB gadget network (NCM 172.16.42.2, RNDIS 192.168.62.1)
DefaultDependencies=no
After=sysinit.target
Before=network-pre.target ssh.service
Wants=network-pre.target
[Service]
Type=oneshot
RemainAfterExit=yes
# wrapper from scripts/phone/: keeps the gadget address off the dock's Ethernet adapter
ExecStart=/usr/sbin/p3s-gadget-start
ExecStop=/usr/sbin/p3s-gadget-down
[Install]
WantedBy=multi-user.target
EOF
# dwc3 has no shutdown hook: if the final reset fails, the gadget stays half-alive on the host's
# bus (this stalled the laptop's xHCI on 2026-12-10). Detach it before the kernel is asked to reset.
cat > "$R/usr/sbin/p3s-gadget-down" <<'EOF'
#!/bin/sh
# Detach the USB gadget so the host sees a clean unplug. Safe to run twice.
for g in /sys/kernel/config/usb_gadget/*; do
  [ -e "$g/UDC" ] || continue
  [ -n "$(cat "$g/UDC" 2>/dev/null)" ] && echo "" > "$g/UDC" 2>/dev/null
done
for u in /sys/class/udc/*; do
  [ -e "$u/soft_connect" ] && echo disconnect > "$u/soft_connect" 2>/dev/null
done
exit 0
EOF
chmod 755 "$R/usr/sbin/p3s-gadget-down"
mkdir -p "$R/usr/lib/systemd/system-shutdown"
ln -sf /usr/sbin/p3s-gadget-down "$R/usr/lib/systemd/system-shutdown/p3s-gadget-down"
# Wi-Fi: the PCIe link is not brought up by the kernel on its own; stage 7 binds brcmfmac.
# Escape hatch from the rescue shell: touch /etc/p3s-no-wifi on the root filesystem.
cat > "$R/etc/systemd/system/p3s-wifi.service" <<'EOF'
[Unit]
Description=Bring up PCIe and the BCM4389 Wi-Fi (brcmfmac)
After=p3s-gadget.service ssh.service
ConditionPathExists=!/etc/p3s-no-wifi
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/p3s-pcie-init --target 7
TimeoutStartSec=120
[Install]
WantedBy=multi-user.target
EOF
cat > "$R/etc/NetworkManager/conf.d/10-p3s-gadget.conf" <<'EOF'
[keyfile]
unmanaged-devices=interface-name:ncm*;interface-name:rndis*;interface-name:usb*
EOF
cat > "$R/etc/systemd/system/grow-rootfs.service" <<'EOF'
[Unit]
Description=Grow the root filesystem to fill the userdata partition (first boot)
ConditionPathExists=!/var/lib/grow-rootfs.done
After=systemd-remount-fs.service
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'resize2fs "$(findmnt -n -o SOURCE /)" && touch /var/lib/grow-rootfs.done'
[Install]
WantedBy=multi-user.target
EOF
echo "== thermal + cpufreq drivers at boot, charge limit, soak test (scripts/phone/ in the repo)"
[ -x "$PHONE_FILES/p3s-charge-limit" ] || { echo "$PHONE_FILES/p3s-charge-limit missing: copy scripts/phone/ there" >&2; exit 1; }
printf '# Thermal sensors first, then CPU frequency scaling (throttled by the thermal zones).\nexynos_acpm_thermal\nexynos2100_acpm_cpufreq\n' \
  > "$R/etc/modules-load.d/p3s-thermal.conf"
install -m755 "$PHONE_FILES/p3s-charge-limit" "$PHONE_FILES/p3s-soak" "$R/usr/sbin/"
install -m644 "$PHONE_FILES/p3s-charge-limit.service" "$R/etc/systemd/system/p3s-charge-limit.service"
install -m644 "$PHONE_FILES/p3s-charge-limit.default" "$R/etc/default/p3s-charge-limit"
echo "== server configuration (scripts/phone/rootfs/ in the repo): modules, swap, sysctl, sshd, updates, docker, watchdog"
[ -d "$PHONE_FILES/rootfs/etc" ] || { echo "$PHONE_FILES/rootfs missing: copy scripts/phone/ there" >&2; exit 1; }
cp -r --no-preserve=mode,ownership "$PHONE_FILES/rootfs/etc/." "$R/etc/"
install -m755 "$PHONE_FILES/p3s-watchdog" "$PHONE_FILES/p3s-wg-setup" "$PHONE_FILES/p3s-gadget-start" \
  "$PHONE_FILES/p3s-status-screen" "$R/usr/sbin/"
install -D -m755 "$PHONE_FILES/p3s-nettest" "$R/usr/local/bin/p3s-nettest"
install -D -m755 "$PHONE_FILES/p3s-uwb" "$R/usr/sbin/p3s-uwb"
install -D -m755 "$PHONE_FILES/p3s-modem" "$R/usr/sbin/p3s-modem"
install -D -m755 "$PHONE_FILES/p3s-usbc-recover" "$R/usr/sbin/p3s-usbc-recover"
install -D -m755 "$PHONE_FILES/p3s-usb3-recover" "$R/usr/sbin/p3s-usb3-recover"

echo "== firmware: Wi-Fi (BCM4389 C1 pair from the stock firmware) and the RTL8153 dock Ethernet"
FW="${WIFI_FW:-$BASE/firmware/stock/wifi-fw}"
[ -s "$FW/bcmdhd_sta.bin_c1" ] && [ -s "$FW/nvram.txt_ES40_semco_c1" ] || { echo "$FW: stock Wi-Fi firmware missing" >&2; exit 1; }
install -D -m644 "$FW/bcmdhd_sta.bin_c1" "$R/usr/lib/firmware/brcm/brcmfmac4389-pcie.bin"
install -m644 "$FW/nvram.txt_ES40_semco_c1" "$R/usr/lib/firmware/brcm/brcmfmac4389-pcie.txt"
install -m644 "$FW/bcmdhd_clm.blob" "$R/usr/lib/firmware/brcm/brcmfmac4389-pcie.clm_blob"
mkdir -p "$R/usr/lib/firmware/brcm-p3s"; cp --no-preserve=mode,ownership "$FW"/* "$R/usr/lib/firmware/brcm-p3s/"
# Bluetooth patch file, same treatment as in build-rescue.sh (the copy in the boot image is the
# one used at boot; this one serves a driver reload)
if [ -s "$FW/bcm4389C1_semco.hcd" ]; then
  if [ "$(head -c 3 "$FW/bcm4389C1_semco.hcd" | od -An -tx1 | tr -d ' \n')" = 4cfc08 ]; then
    tail -c +12 "$FW/bcm4389C1_semco.hcd" > "$R/usr/lib/firmware/brcm/BCM.samsung,p3s.hcd"
  else
    cp "$FW/bcm4389C1_semco.hcd" "$R/usr/lib/firmware/brcm/BCM.samsung,p3s.hcd"
  fi
fi
# UWB (optional): Samsung's firmware and configuration for the SR100T, if they were extracted
UWBFW="${UWB_FW:-$BASE/firmware/stock/uwb-fw}"
if [ -s "$UWBFW/libsr100t_prod_fw.bin" ] && [ -s "$UWBFW/libuwb-nxp.conf" ]; then
  install -D -m644 "$UWBFW/libsr100t_prod_fw.bin" "$R/usr/lib/firmware/uwb/libsr100t_prod_fw.bin"
  install -m644 "$UWBFW/libuwb-nxp.conf" "$R/usr/lib/firmware/uwb/libuwb-nxp.conf"
else echo "note: $UWBFW has no UWB firmware; p3s-uwb will not work until it is added" >&2; fi
# TBS5530 USB TV tuner (optional): firmware from TBS's own package, if it was downloaded
TBSFW="${TBS_FW:-$BASE/firmware/tbs}"
if [ -s "$TBSFW/dvb-usb-id5530.fw" ] && [ -s "$TBSFW/dvb-demod-m88rs6060.fw" ]; then
  install -m644 "$TBSFW/dvb-usb-id5530.fw" "$TBSFW/dvb-demod-m88rs6060.fw" "$R/usr/lib/firmware/"
else echo "note: $TBSFW has no tuner firmware; a TBS5530 will not start until it is added" >&2; fi
mkdir -p "$R/usr/lib/firmware/rtl_nic"
if [ -s /lib/firmware/rtl_nic/rtl8153a-4.fw.zst ]; then
  zstd -dqf /lib/firmware/rtl_nic/rtl8153a-4.fw.zst -o "$R/usr/lib/firmware/rtl_nic/rtl8153a-4.fw"
elif [ -s /lib/firmware/rtl_nic/rtl8153a-4.fw ]; then
  install -m644 /lib/firmware/rtl_nic/rtl8153a-4.fw "$R/usr/lib/firmware/rtl_nic/"
else
  echo "warning: rtl_nic/rtl8153a-4.fw not found on this machine (r8152 works without it)" >&2
fi

# Wi-Fi profile: optional file with SSID=... and PSK=... lines (never kept in the repo).
if [ -n "${WIFI_CONF:-}" ] && [ -s "$WIFI_CONF" ]; then
  W_SSID=$(sed -n 's/^SSID=//p' "$WIFI_CONF"); W_PSK=$(sed -n 's/^PSK=//p' "$WIFI_CONF")
  install -d -m700 "$R/etc/NetworkManager/system-connections"
  ( umask 077; printf '[connection]\nid=home-wifi\ntype=wifi\nautoconnect=true\n\n[wifi]\nmode=infrastructure\nssid=%s\n\n[wifi-security]\nkey-mgmt=wpa-psk\npsk=%s\n\n[ipv4]\nmethod=auto\n\n[ipv6]\nmethod=auto\n' \
      "$W_SSID" "$W_PSK" > "$R/etc/NetworkManager/system-connections/home-wifi.nmconnection" )
  echo "   Wi-Fi profile home-wifi included"
else
  echo "   no WIFI_CONF given: the image has no Wi-Fi profile (add one with nmcli over USB or Ethernet)"
fi
chroot "$R" systemctl enable ssh.service ssh-hostkeys.service p3s-gadget.service p3s-wifi.service grow-rootfs.service \
  p3s-charge-limit.service p3s-watchdog.service p3s-status-screen.service p3s-usbc-recover.service \
  docker.service containerd.service apparmor.service \
  NetworkManager.service systemd-timesyncd.service systemd-resolved.service > /dev/null 2>&1
chroot "$R" systemctl disable NetworkManager-wait-online.service systemd-networkd-wait-online.service > /dev/null 2>&1 || true
# The kernel command line has console=ttyGS0, so systemd starts a login prompt on the gadget
# serial port. With no USB host attached its write blocks for ever while it holds the console
# lock, and PID 1 then hangs on the next unit that needs a terminal (seen 2026-12-11: systemctl
# timed out). Nobody can log in there anyway (all passwords are locked). tty1 belongs to the
# status page.
chroot "$R" systemctl mask serial-getty@ttyGS0.service getty@tty1.service > /dev/null 2>&1
chroot "$R" systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target > /dev/null 2>&1
echo 'en_US.UTF-8 UTF-8' > "$R/etc/locale.gen"; chroot "$R" locale-gen > /dev/null
ln -sf /run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"
chroot "$R" apt-get clean; rm -rf "$R"/var/lib/apt/lists/*

echo "== sanity"
[ -x "$R/usr/lib/systemd/systemd" ] && [ -L "$R/sbin/init" ] && [ -x "$R/usr/sbin/sshd" ]
[ -s "$R/root/.ssh/authorized_keys" ] && [ -d "$R/usr/lib/modules/$KREL" ]
[ -s "$R/usr/lib/modules/$KREL/extra/p3s_poweroff.ko" ] || { echo "p3s_poweroff.ko missing: power-off would restart the phone" >&2; exit 1; }
grep -q "extra/p3s_poweroff.ko" "$R/usr/lib/modules/$KREL/modules.dep"
[ -x "$R/usr/bin/dockerd" ] && [ -x "$R/usr/bin/wg" ] && [ -s "$R/usr/lib/firmware/brcm/brcmfmac4389-pcie.bin" ]
python3 -m json.tool "$R/etc/docker/daemon.json" > /dev/null
[ -x "$R/usr/bin/python3" ] || { echo "python3 missing from the rootfs (p3s-charge-limit needs it)" >&2; exit 1; }
for u in $EXTRA_USERS; do chroot "$R" id "$u" > /dev/null; done
# sshd config check needs a host key; the image itself ships none (made on first boot)
ssh-keygen -q -t ed25519 -N '' -f "$R/tmp/sshd-test-key"
mkdir -p "$R/run/sshd"
chroot "$R" /usr/sbin/sshd -t -h /tmp/sshd-test-key
rm -rf "$R/tmp/sshd-test-key" "$R/tmp/sshd-test-key.pub" "$R/run/sshd"
[ -x "$R/usr/sbin/p3s-status-screen" ] && [ -L "$R/etc/systemd/system/serial-getty@ttyGS0.service" ]
grep -q '^SCREEN_SECONDS=' "$R/etc/default/p3s-status-screen"
du -sh "$R"

echo "== ext4 image ($IMG_SIZE, label p3s-root)"
truncate -s "$IMG_SIZE" "$IMG"
mkfs.ext4 -q -F -L p3s-root -E lazy_itable_init=0,lazy_journal_init=0 -d "$R" "$IMG"
e2fsck -fn "$IMG" > /dev/null
rm -rf "$R"
chown "$OWNER:" "$IMG"
stat -c 'bytes=%s' "$IMG"; sha256sum "$IMG"
