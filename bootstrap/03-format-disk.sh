#!/bin/bash

[[ ${BOOTSTRAP_DEBUG} ]] && set -x
[[ $(whoami) == 'root' ]] || { echo "${0} must be run as root!" ; exit 100 ; }

set -euo pipefail

DIR=$(dirname ${0})
. ${DIR}/vars.sh
[[ -e ${DIR}/.vars.sh ]] && . ${DIR}/.vars.sh

SYS_DISK=/dev/disk/by-id/${DISK_ID}

[[ -b ${SYS_DISK} ]] || { echo "Disk Device ${SYS_DISK} does not exist" ; exit 1 ; }

if [[ -t 0 ]] ; then
	read -sp "Passphrase: " P ; echo
	read -sp "Passphrase again: " P2 ; echo
else
	P=$(cat)
	P2=${P}
fi
[[ "${#P}" -ge 1 && "${P}" == "${P2}" ]] || { echo "Passphrase empty or does not match" ; exit 1 ; }

dmsetup remove_all -f
blockdev --rereadpt ${SYS_DISK} && sleep 1
dd if=/dev/zero of=${SYS_DISK} bs=512c count=2048 status=noxfer
dd if=/dev/zero of=${SYS_DISK} bs=512c seek=$(($(lsblk -n -b -d -o SIZE ${SYS_DISK}) / 512 - 32)) bs=512 count=32 status=noxfer
udevadm trigger && udevadm settle && sleep 1
blockdev --rereadpt ${SYS_DISK} && sleep 1

parted ---pretend-input-tty ${SYS_DISK} <<EOF
mklabel gpt
mkpart primary 0% 512M
name 1 "EFI System Partition"
toggle 1 boot
mkpart primary 512M 100%
name 2 "Gentoo GNU/Linux"
EOF
udevadm trigger && udevadm settle && sleep 1
blockdev --rereadpt ${SYS_DISK} && sleep 1

while [[ ! -b ${SYS_DISK}-part1 ]] ; do
	echo "Waiting for ${SYS_DISK}-part1"
	sleep 1
done
sleep 1
mkfs.vfat -F 32 ${SYS_DISK}-part1

while [[ ! -b ${SYS_DISK}-part2 ]] ; do
	echo "Waiting for ${SYS_DISK}-part2"
	sleep 1
done
sleep 1

SYS_PART_UUID=$(blkid -o value -s UUID ${SYS_DISK}-part2)
SYS_SN=$(cat /sys/class/dmi/id/product_serial | tr '[A-Z]' ['a-z'])

pvcreate -ff -y ${SYS_DISK}-part2
vgcreate -y vg.${SYS_SN} ${SYS_DISK}-part2
lvcreate -y -L 128G vg.${SYS_SN} -n root
lvcreate -y -L 128G vg.${SYS_SN} -n var
lvcreate -y -L 64G vg.${SYS_SN} -n log
lvcreate -y -L 32G vg.${SYS_SN} -n audit
lvcreate -y -l 100%FREE vg.${SYS_SN} -n home

for LV in root var log audit home ; do
	INTEGRITY=""
	[ "${LV}" != "home" ] && INTEGRITY="--integrity=hmac-sha256"
	cryptsetup -q luksFormat --type luks2 --label=${LV} --perf-no_read_workqueue --perf-no_write_workqueue ${INTEGRITY} /dev/vg.${SYS_SN}/${LV} <<<${P}
	LV_UUID=$(blkid -o value -s UUID /dev/vg.${SYS_SN}/${LV})
	PASSWORD="${P}" systemd-cryptenroll --tpm2-device=auto /dev/vg.${SYS_SN}/${LV}
	cryptsetup -q open /dev/vg.${SYS_SN}/${LV} luks-${LV_UUID}
	mkfs.xfs -L ${LV} -f /dev/mapper/luks-${LV_UUID}

	[ "${LV}" == "root" ] && MNT=/mnt || MNT=${MNT}/${LV}
	[ "${LV}" == "home" ] && MNT=/mnt/home
	mkdir -p -m 0 ${MNT}
	mount /dev/mapper/luks-${LV_UUID} ${MNT}
done

udevadm trigger && udevadm settle && sleep 1

umount -R /mnt
dmsetup remove_all -f
