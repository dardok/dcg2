#!/bin/bash

[[ ${BOOTSTRAP_DEBUG} ]] && set -x
[[ $(whoami) == 'root' ]] || { echo "${0} must be run as root!" ; exit 100 ; }

set -euo pipefail

DIR=$(dirname ${0})
. ${DIR}/vars.sh
[[ -e ${DIR}/.vars.sh ]] && . ${DIR}/.vars.sh

USB_DISK=/dev/disk/by-id/${USB_ID}

[[ -b ${USB_DISK}-part3 ]] || { echo "USB Partition ${USB_DISK}-part3 does not exist" ; exit 1 ; }

if [[ -t 0 ]] ; then
	read -sp "Passphrase: " P ; echo
else
	P=$(cat)
fi
[[ "${#P}" -ge 1 ]] || { echo "Passphrase empty" ; exit 1 ; }

KEYSTORE=/root/.keystore
cryptsetup open ${USB_DISK}-part3 keystore <<<${P}
mkdir -p -m 0 ${KEYSTORE} 
mount /dev/mapper/keystore ${KEYSTORE}

# setsebool -P systemd_tmpfiles_manage_all on
# setsebool -P global_ssp on
# setsebool -P allow_polyinstantiation on
# setsebool -P user_tcp_server on
# setsebool -P user_udp_server on
# setsebool -P kernel_module_load_net_admin on

semanage login -a -s root root
sed -i -e 's/^root.*/root ALL=(ALL:ALL) ROLE=sysadm_r TYPE=sysadm_t NOPASSWD: ALL/g' /etc/sudoers

# useradd -G wheel toor
# semanage login -a -s staff_u toor
# printf "toor:$(openssl rand -base64 16)" | chpasswd
# mkdir -m 0750 /home/toor/.ssh && cat > /home/toor/.ssh/authorized_keys <<EOF                                                                                                                                                            
# ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL6fabrxoskifxFtfW/9U9pr2xHsTCcdb1nhzgYm1m6t dkleiner@briar
# EOF
# chown -R toor:toor /home/toor/.ssh

setenforce 0
pvcreate -ff -y /dev/nvme0n1
vgcreate -y vg.data /dev/nvme0n1
lvcreate -y -l 100%FREE vg.data -n data
cryptsetup -q luksFormat --type luks2 --label=data --perf-no_read_workqueue --perf-no_write_workqueue --integrity=hmac-sha256 --use-directio /dev/vg.data/data <<<${P}
DATA_UUID=$(blkid -o value -s UUID /dev/vg.data/data)
PASSWORD="${P}" systemd-cryptenroll --tpm2-device=auto /dev/vg.data/data
cryptsetup -q open /dev/vg.data/data luks-${DATA_UUID}
mkfs.btrfs -L data -f /dev/mapper/luks-${DATA_UUID}
cat >> /etc/crypttab <<EOF
luks-${DATA_UUID} UUID=${DATA_UUID} none luks,tpm2-device=auto
EOF
cat >> /etc/fstab <<EOF
/dev/mapper/luks-${DATA_UUID} /data btrfs defaults,nodev,nosuid 0 2
EOF
mkdir -m 0 /data
systemctl daemon-reload
systemctl restart local-fs.target

