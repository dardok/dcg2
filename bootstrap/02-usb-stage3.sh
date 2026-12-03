#!/bin/bash

[[ ${BOOTSTRAP_DEBUG} ]] && set -x
[[ $(whoami) == 'root' ]] || { echo "${0} must be run as root!" ; exit 100 ; }

set -euo pipefail

DIR=$(dirname ${0})
. ${DIR}/vars.sh
[[ -e ${DIR}/.vars.sh ]] && . ${DIR}/.vars.sh

USB_DISK=/dev/disk/by-id/${USB_ID}

[[ -b ${USB_DISK}-part1 ]] || { echo "USB Partition ${USB_DISK}-part1 does not exist" ; exit 1 ; }
[[ -b ${USB_DISK}-part2 ]] || { echo "USB Partition ${USB_DISK}-part2 does not exist" ; exit 1 ; }
[[ -b ${USB_DISK}-part3 ]] || { echo "USB Partition ${USB_DISK}-part3 does not exist" ; exit 1 ; }

if [[ -t 0 ]] ; then
	read -sp "Passphrase: " P ; echo
else
	P=$(cat)
fi
[[ "${#P}" -ge 1 ]] || { echo "Passphrase empty" ; exit 1 ; }

if [[ ! -d /mnt/boot ]] ; then
	mkdir -m 0755 -p /mnt
	mount ${USB_DISK}-part2 /mnt
	mkdir -m 0 -p /mnt/boot
	mount ${USB_DISK}-part1 /mnt/boot
fi
KEYSTORE=/mnt/root/.keystore
if [[ ! -b /dev/mapper/keystore ]] ; then
	cryptsetup open ${USB_DISK}-part3 keystore <<<${P}
	mkdir -m 0 -p ${KEYSTORE}
	mount /dev/mapper/keystore ${KEYSTORE}
fi

if [[ ! -e /mnt/etc/os-release ]] ; then
	LATEST_STAGE3=${AUTOBUILDS}/$(curl -fsSLo - ${AUTOBUILDS}/latest-stage3-amd64-hardened-selinux-systemd.txt | awk '/stage3/ { print $1 }')
	curl -fsSLo - ${LATEST_STAGE3} | tar -C /mnt -Jxf -
fi

cat /run/systemd/resolve/resolv.conf > /mnt/etc/resolv.conf

mkdir -m 0 -p /mnt/{dev,proc,sys,run,tmp,var/tmp,run}
mount -t proc proc /mnt/proc
mount --rbind /sys /mnt/sys
mount --rbind /dev /mnt/dev
mount --rbind /run /mnt/run
mount --make-rslave /mnt/sys
mount --make-rslave /mnt/dev
mount --make-rslave /mnt/run
mount -t tmpfs tmpfs /mnt/tmp
mount -t tmpfs tmpfs /mnt/var/tmp

TERM=xterm chroot /mnt <<"EOC"
export PROMPT_DIRTRIM=
set -euo pipefail

ln -sfn ../usr/share/zoneinfo/UTC /etc/localtime
printf "C\nen_US\n" > /etc/locale.gen
locale-gen && eselect locale set "en_US.UTF-8"
. /etc/profile

kill_gpg_agents() {
	gpgconf --homedir /etc/portage/gnupg --kill all
	gpgconf --homedir /root/.keystore/gpg --kill all
}
trap kill_gpg_agents EXIT

getuto

DCG_SEC_ID=$(gpg --homedir /root/.keystore/gpg --quiet --no-permission-warning --list-secret-keys --keyid-format long --with-colons | grep -A1 "^sec" | tail -1 | awk -F: '{ print $10 }')
DCG_SSB_ID=$(gpg --homedir /root/.keystore/gpg --quiet --no-permission-warning --list-secret-keys --keyid-format long --with-colons | grep -A1 "^ssb" | tail -1 | awk -F: '{ print $10 }')
gpg --quiet --no-permission-warning --homedir /root/.keystore/gpg --batch --export-secret-key --armor --pinentry-mode loopback --passphrase-file /root/.keystore/gpg/pass ${DCG_SEC_ID} | \
	gpg --quiet --no-permission-warning --homedir /etc/portage/gnupg --batch --import --pinentry-mode loopback --passphrase-file /etc/portage/gnupg/pass
cat /root/.keystore/gpg/pass /etc/portage/gnupg/pass /etc/portage/gnupg/pass | \
	gpg --quiet --no-permission-warning --homedir /etc/portage/gnupg --batch --command-fd 0 --pinentry-mode loopback --edit-key ${DCG_SEC_ID} passwd save
printf "5\ny\n" | gpg --quiet --no-permission-warning --homedir /etc/portage/gnupg --batch --command-fd 0 --pinentry-mode loopback --edit-key ${DCG_SEC_ID} trust save
gpg --quiet --no-permission-warning --homedir /etc/portage/gnupg --batch --yes --no-tty --passphrase-file /etc/portage/gnupg/pass --pinentry-mode loopback --quick-lsign-key ${DCG_SEC_ID}
printf "y\ny\n" | gpg --quiet --no-permission-warning --homedir /etc/portage/gnupg --batch --yes --no-tty --passphrase-file /etc/portage/gnupg/pass --pinentry-mode loopback --lsign-key ${DCG_SSB_ID}
DCG_SSB_ID=$(gpg --homedir /etc/portage/gnupg --quiet --no-permission-warning --list-secret-keys --keyid-format long | grep -A2 "DCG GPG" | tail -1 | xargs)

cat > /etc/portage/make.conf <<-"EOF"
COMMON_FLAGS="-O2 -pipe"
CFLAGS="${COMMON_FLAGS}"
CXXFLAGS="${COMMON_FLAGS}"
FCFLAGS="${COMMON_FLAGS}"
FFLAGS="${COMMON_FLAGS}"

LC_MESSAGES="C.UTF-8"

FEATURES="buildpkg binpkg-signing getbinpkg binpkg-request-signature"
BINPKG_FORMAT="gpkg"
BINPKG_GPG_SIGNING_GPG_HOME="/etc/portage/gnupg"
BINPKG_GPG_SIGNING_BASE_COMMAND="/usr/bin/flock /var/lock/portage-binpkg-gpg.lock /usr/bin/gpg --quiet --no-permission-warning --batch --sign --armor --pinentry-mode loopback --passphrase-file /etc/portage/gnupg/pass [PORTAGE_CONFIG]"
SECUREBOOT_SIGN_KEY="/root/.keystore/pki/secureboot/DCG_DB.key"
SECUREBOOT_SIGN_CERT="/root/.keystore/pki/secureboot/DCG_DB.crt"
EOF
printf "BINPKG_GPG_SIGNING_KEY=\"0x${DCG_SSB_ID}\"\n" >> /etc/portage/make.conf

emerge-webrsync && eselect news read --quiet ; eselect news purge

rm -fr /var/db/repos/dcg2
mkdir -p /var/db/repos/dcg2
curl -fsSLo - https://github.com/dardok/dcg2/archive/refs/heads/main.tar.gz | \
	tar -C /var/db/repos/dcg2 -zvxf - --strip-components=1
chown -R portage:portage /var/db/repos/dcg2

[ -h /etc/portage/make.profile ] && rm -f /etc/portage/make.profile
mkdir -p /etc/portage/make.profile
echo 8 > /etc/portage/make.profile/eapi
cat > /etc/portage/make.profile/parent <<-EOF
dcg2:dcg/bootstrap
EOF

mkdir -p /etc/portage/repos.conf
cat > /etc/portage/repos.conf/dcg2.conf <<-EOF
[dcg2]
location = /var/db/repos/dcg2
masters = gentoo
priority = 100
EOF

mkdir -p /etc/portage/binrepos.conf
cat > /etc/portage/binrepos.conf/gentoobinhost.conf <<-EOF
[gentoobinhost]
priority = 1
sync-uri = https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64
EOF

mkdir -p /etc/portage/package.use
cat > /etc/portage/package.use/targets <<EOF
*/* PYTHON_TARGETS: -* python3_14
*/* PYTHON_SINGLE_TARGET: -* python3_14
EOF

cat > /etc/kernel/cmdline <<EOF
root=UUID=$(blkid -o value -s UUID /dev/disk/by-label/bootstrap) rootflags=rw rw console=tty0 console=ttyS1,115200n8 audit=0 audit_backlog_limit=8192 lsm=landlock,selinux enforcing=0
EOF

cat > /etc/fstab <<EOF
LABEL=bootstrap / ext4 rw,noatime 0 1
EOF

cat > /etc/kernel/uki.conf <<EOF
[UKI]
SecureBootSigningTool=sbsign
SecureBootPrivateKey=/root/.keystore/pki/secureboot/DCG_DB.key
SecureBootCertificate=/root/.keystore/pki/secureboot/DCG_DB.crt
EOF

emerge -jvbkUDut --keep-going @world || emerge -jvbkUDut --keep-going @world
emerge -jvbk1 $(qlist -IU | grep " python_targets_python3_13" | awk '{ print $1 }' | tr '\n' ' ')
CLEAN_DELAY=0 emerge -c
eselect news read --quiet ; eselect news purge
eselect editor set vim
etc-update --automode -5
eix-update
eclean-pkg -d
eclean-dist

git config --global --add safe.directory /var/db/repos/dcg2
rm -fr /var/db/repos/dcg2
git -C /var/db/repos clone https://github.com/dardok/dcg2.git
chown -R portage:portage /var/db/repos/dcg2
cat >> /etc/portage/repos.conf/dcg2.conf <<-EOF
sync-type = git
sync-uri = https://github.com/dardok/dcg2.git
EOF

mkdir -p /etc/systemd/system/{,serial-}getty@.service.d

cat > /etc/systemd/system/getty@.service.d/autologin.conf <<-"EOF"
[Service]
Environment=TERM=vt-utf8
ExecStart=
ExecStart=-/usr/bin/agetty --autologin root --noreset --noclear --issue-file=/etc/issue:/etc/issue.d:/run/issue.d:/usr/lib/issue.d - ${TERM}
EOF

cat > /etc/systemd/system/serial-getty@.service.d/autologin.conf <<-"EOF"
[Service]
Environment=TERM=vt-utf8
ExecStart=
ExecStart=-/usr/bin/agetty --autologin root --noreset --noclear --keep-baud 115200,57600,38400,9600 - ${TERM}
EOF

systemctl enable systemd-networkd

cat > /etc/systemd/timesyncd.conf <<EOF
[Time]
NTP=192.168.180.1
EOF
systemctl enable systemd-timesyncd

cat > /etc/systemd/resolved.conf <<EOF
[Resolve]
DNS=192.168.180.1
Domains=largedata.net
DNSSEC=no
DNSOverTLS=no
LLMNR=no
EOF
systemctl enable systemd-resolved

systemctl enable sshd.socket
ssh-keygen -A
mkdir -p -m 0750 /root/.ssh && cat > /root/.ssh/authorized_keys <<EOF                                                                                                                                                            
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL6fabrxoskifxFtfW/9U9pr2xHsTCcdb1nhzgYm1m6t dkleiner@briar
EOF

semanage login -a -s root root
sed -i -e 's/^root.*/root ALL=(ALL:ALL) ROLE=sysadm_r TYPE=sysadm_t NOPASSWD: ALL/g' /etc/sudoers

setfiles -v /etc/selinux/mcs/contexts/files/file_contexts /

gpgconf --homedir /etc/portage/gnupg --kill all
gpgconf --homedir /root/.keystore/gpg --kill all

rm -fr /etc/resolv.conf
EOC

printf "${HOST}\n" > /mnt/etc/hostname
cat > /mnt/etc/systemd/network/mgmt.network <<EOF
[Match]
MACAddress=${MACADDRESS}

[Network]
Address=${IPADDRESS}
Gateway=${GATEWAY}

[Link]
MTUBytes=9000
EOF

[[ -e ${DIR}/.vars.sh ]] && cp ${DIR}/.vars.sh /mnt/root/vars.sh && ln -sfn /mnt/var/db/repos/dcg2/bootstrap/.vars.sh /root/vars.sh

sleep 1

umount -R /mnt

cryptsetup close keystore
