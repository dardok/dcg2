#!/bin/bash

[[ ${BOOTSTRAP_DEBUG} ]] && set -x
[[ $(whoami) == 'root' ]] || { echo "${0} must be run as root!" ; exit 100 ; }

set -euo pipefail

DIR=$(dirname ${0})
. ${DIR}/vars.sh
[[ -e ${DIR}/.vars.sh ]] && . ${DIR}/.vars.sh

[[ -b /dev/disk/by-id/${DISK_ID}-part2 ]] || { echo "Disk Partition /dev/disk/by-id/${DISK_ID}-part2 does not exist" ; exit 1 ; }
[[ -b /dev/disk/by-id/${USB_ID}-part3 ]] || { echo "USB Partition /dev/disk/by-id/${USB_ID}-part3 does not exist" ; exit 1 ; }

SYS_DISK=/dev/disk/by-id/${DISK_ID}

if [[ -t 0 ]] ; then
	read -sp "Passphrase: " P ; echo
else
	P=$(cat)
fi
[[ "${#P}" -ge 1 ]] || { echo "Passphrase empty" ; exit 1 ; }

SN=$(cat /sys/class/dmi/id/product_serial | tr '[A-Z]' ['a-z'])
UUID=$(blkid -o value -s UUID ${SYS_DISK}-part2)
cryptsetup -q open ${SYS_DISK}-part2 luks-${UUID} <<<${P}
udevadm trigger && udevadm settle
vgchange -ay

mount /dev/vg.${SN}/root /mnt
mount /dev/vg.${SN}/var /mnt/var
mount /dev/vg.${SN}/log /mnt/var/log
mount /dev/vg.${SN}/audit /mnt/var/log/audit
mount /dev/vg.${SN}/home /mnt/home
mkdir -m 0 -p /mnt/boot
mount ${SYS_DISK}-part1 /mnt/boot

KEYSTORE=/mnt/root/.keystore
cryptsetup open /dev/disk/by-id/${USB_ID}-part3 keystore <<<${P}
mkdir -m 0 -p ${KEYSTORE}
mount /dev/mapper/keystore ${KEYSTORE}

if [ ! -e /mnt/etc/os-release ] ; then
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

git -C /mnt/var/db/repos clone https://github.com/dardok/dcg2.git
chown -R portage:portage /mnt/var/db/repos/dcg2

tar -C /var/cache -cf - binpkgs distfiles | tar -C /mnt/var/cache -xf -

TERM=xterm SYS_DISK=${SYS_DISK} SN=${SN} UUID=${UUID} chroot /mnt <<"EOC"
export PROMPT_DIRTRIM=
set -euo pipefail

umount /sys/fs/selinux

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
WARNING_FLAGS="-Werror=odr -Werror=lto-type-mismatch -Werror=strict-aliasing"

COMMON_FLAGS="-O2 -pipe -march=znver3 -flto ${WARNING_FLAGS}"
CFLAGS="${COMMON_FLAGS}"
CXXFLAGS="${COMMON_FLAGS}"
FCFLAGS="${COMMON_FLAGS}"
FFLAGS="${COMMON_FLAGS}"

LC_MESSAGES="C.UTF-8"

MAKEOPTS="-j24 -l23"
EMERGE_DEFAULT_OPTS="--keep-going --with-bdeps y -j24 --load-average=23"

CPU_FLAGS_X86="aes avx avx2 f16c fma3 mmx mmxext pclmul popcnt rdrand sse sse2 sse3 sse4_1 sse4_2 ssse3 sse4a sha vpclmulqdq"
VIDEO_CARDS="dummy"
AMDGPU_TARGETS=""
USE="${USE} lto pgo"

FEATURES="buildpkg binpkg-signing binpkg-request-signature"
BINPKG_FORMAT="gpkg"
BINPKG_GPG_SIGNING_GPG_HOME="/etc/portage/gnupg"
BINPKG_GPG_SIGNING_BASE_COMMAND="/usr/bin/flock /var/lock/portage-binpkg-gpg.lock /usr/bin/gpg --quiet --no-permission-warning --batch --sign --armor --pinentry-mode loopback --passphrase-file /etc/portage/gnupg/pass [PORTAGE_CONFIG]"
SECUREBOOT_SIGN_KEY="/root/.keystore/pki/secureboot/DCG_DB.key"
SECUREBOOT_SIGN_CERT="/root/.keystore/pki/secureboot/DCG_DB.crt"
EOF
printf "BINPKG_GPG_SIGNING_KEY=\"0x${DCG_SSB_ID}\"\n" >> /etc/portage/make.conf

emerge-webrsync && eselect news read --quiet ; eselect news purge

[ -h /etc/portage/make.profile ] && rm -f /etc/portage/make.profile
mkdir -p /etc/portage/make.profile
echo 8 > /etc/portage/make.profile/eapi
cat > /etc/portage/make.profile/parent <<-EOF
dcg2:dcg/hosts/actor
EOF

mkdir -p /etc/portage/repos.conf
cat > /etc/portage/repos.conf/dcg2.conf <<-EOF
[dcg2]
location = /var/db/repos/dcg2
masters = gentoo
sync-type = git
sync-uri = https://github.com/dardok/dcg2.git
priority = 100
EOF

mkdir -p /etc/portage/package.use
cat > /etc/portage/package.use/targets <<EOF
*/* PYTHON_TARGETS: -* python3_14
*/* PYTHON_SINGLE_TARGET: -* python3_14
EOF

BOOT_UUID=$(blkid -o value -s UUID ${SYS_DISK}-part1)
ROOT_UUID=$(blkid -o value -s UUID /dev/disk/by-label/root)

cat > /etc/kernel/cmdline <<EOF
root=UUID=${ROOT_UUID} rd.luks.uuid=${UUID} rd.luks.options=tpm2-device=auto rd.lvm.lv=vg.${SN}/root rootflags=rw,relatime rw console=tty1 console=ttyS1,115200n8 crashkernel=1024M,high audit=1 audit_backlog_limit=8192 lsm=landlock,selinux enforcing=1 fips=1 kvm_amd.sev=1 kvm_amd.sev_es=1 kvm_amd.sev_snp=1
EOF

cat > /etc/crypttab <<EOF
luks-${UUID} UUID=${UUID} none luks,tpm2-device=auto
EOF

cat > /etc/fstab <<EOF
UUID=${BOOT_UUID} /boot vfat defaults,umask=0077,shortname=winnt,nodev,nosuid 0 2
LABEL=root / xfs defaults,x-systemd.device-timeout=0 0 1
LABEL=var /var xfs defaults,x-systemd.device-timeout=0 0 2
LABEL=log /var/log xfs defaults,x-systemd.device-timeout=0 0 2
LABEL=audit /var/log/audit xfs defaults,x-systemd.device-timeout=0 0 2
LABEL=home /home btrfs defaults,x-systemd.device-timeout=0 0 2
EOF

cat > /etc/kernel/uki.conf <<EOF
[UKI]
SecureBootSigningTool=sbsign
SecureBootPrivateKey=/root/.keystore/pki/secureboot/DCG_DB.key
SecureBootCertificate=/root/.keystore/pki/secureboot/DCG_DB.crt
EOF

USE="-openldap" emerge -jvbkUDut --keep-going @world && emerge -jvbkUDut --keep-going @world || exit 1
CLEAN_DELAY=0 emerge -c
eselect news read --quiet ; eselect news purge
eselect editor set vim
eix-update

cat > /etc/portage/make.profile/packages <<EOF
*sys-kernel/gentoo-sources
EOF
cat > /etc/portage/make.profile/package.use <<EOF
sys-kernel/gentoo-sources experimental symlink
sys-kernel/installkernel efistub
EOF
cat > /etc/portage/make.profile/package.mask <<EOF
>=sys-kernel/gentoo-sources-10
EOF
systemctl enable kernel-bootcfg-boot-successful
emerge -jv1 sys-kernel/gentoo-sources
KVER=$(qlist -ICv -F '%{PVR}' sys-kernel/gentoo-sources)
mkdir -p /usr/src/linux-${KVER}-gentoo-obj
cp /var/db/repos/dcg2/bootstrap/usr/src/linux-obj/.config /usr/src/linux-${KVER}-gentoo-obj
ln -sfn linux-${KVER}-gentoo-obj /usr/src/linux-obj
make -C /usr/src/linux O=/usr/src/linux-obj -j24 modules bzImage
make -C /usr/src/linux O=/usr/src/linux-obj modules_install install

mkdir -p /etc/systemd/system/systemd-tpm2-setup.service.d
cat > /etc/systemd/system/systemd-tpm2-setup.service.d/env.conf <<EOF
[Service]
Environment=SYSTEMD_RELAX_XBOOTLDR_CHECKS=1
EOF

setsebool -P systemd_tmpfiles_manage_all on
setsebool -P global_ssp on
setsebool -P allow_polyinstantiation on
# setsebool -P user_tcp_server on
# setsebool -P user_udp_server on

cp /usr/share/pam/security/faillock.conf /etc/security/faillock.conf
semanage fcontext -a -t etc_t /etc/security/faillock.conf

cat > /etc/pam.d/system-auth <<EOF
#%PAM-1.0

# --- AUTH ---
auth      required      pam_env.so
auth      required      pam_faillock.so preauth silent
auth      [success=3 default=ignore] pam_krb5.so ignore_root try_first_pass
auth      [success=3 default=ignore] pam_unix.so nullok try_first_pass
auth      [default=3]   pam_succeed_if.so uid >= 1000 quiet_success
auth      [success=1 default=2] pam_sss.so use_first_pass
auth      optional      pam_afs_session.so ignore_root nopag
auth      sufficient    pam_group.so
auth      [default=die] pam_faillock.so authfail
auth      required      pam_deny.so

# --- ACCOUNT ---
account   required      pam_faillock.so
account   [success=1 default=ignore] pam_krb5.so ignore_root
account   required      pam_unix.so broken_shadow
account   sufficient    pam_localuser.so
account   sufficient    pam_usertype.so issystem
account   [default=bad success=ok user_unknown=ignore] pam_sss.so
account   required      pam_permit.so

# --- PASSWORD ---
password  required      pam_passwdqc.so min=disabled,12,8,6,5 max=40 passphrase=3 match=4 similar=deny random=42 enforce=everyone retry=3
password  [success=1 default=ignore] pam_krb5.so ignore_root try_first_pass
password  sufficient    pam_unix.so yescrypt shadow nullok try_first_pass use_authtok
password  sufficient    pam_sss.so use_authtok
password  required      pam_deny.so

# --- SESSION ---
session   optional      pam_keyinit.so revoke
session   required      pam_limits.so
session   required      pam_env.so
session   optional      pam_krb5.so ignore_root
session   required      pam_unix.so
session   optional      pam_sss.so
session   optional      pam_afs_session.so ignore_root nopag
EOF

cat > /etc/audit/rules.d/10-base-config.rules  <<EOF
-D
-b 8192
--backlog_wait_time 0
-f 1
EOF
cat > /etc/audit/rules.d/30-stig.rules <<EOF
-a always,exit -F arch=b64 -S adjtimex,settimeofday -F key=time-change
-a always,exit -F arch=b64 -S clock_settime -F a0=0x0 -F key=time-change
-a always,exit -F path=/etc/timezone -F perm=wa -k time-change
-a always,exit -F path=/etc/localtime -F perm=wa -k time-change
-a always,exit -F path=/etc/passwd -F perm=wa -k identity
-a always,exit -F path=/etc/shadow -F perm=wa -k identity
-a always,exit -F path=/etc/group -F perm=wa -k identity
-a always,exit -F path=/etc/gshadow -F perm=wa -k identity
-a always,exit -F path=/etc/krb5.conf -F perm=wa -k authentication
-a always,exit -F path=/etc/pam.d/system-auth -F perm=wa -k authentication
-a always,exit -F path=/etc/pam.d/sudo -F perm=wa -k authentication
-a always,exit -F dir=/etc/security/ -F perm=wa -k authentication
-a always,exit -F path=/etc/ssh/ssh_config -F perm=wa -k authentication
-a always,exit -F dir=/etc/ssh/ssh_config.d/ -F perm=wa -k authentication
-a always,exit -F path=/etc/ssh/sshd_config -F perm=wa -k authentication
-a always,exit -F dir=/etc/ssh/sshd_config.d/ -F perm=wa -k authentication
-a always,exit -F path=/etc/sssd/sssd.conf -F perm=wa -k authentication
-a always,exit -F path=/etc/sudoers -F perm=wa -k actions
-a always,exit -F dir=/etc/sudoers.d/ -F perm=wa -k actions
-a always,exit -F arch=b64 -S sethostname,setdomainname -F key=system-locale
-a always,exit -F path=/etc/locale.gen -F perm=wa -k system-locale
-a always,exit -F path=/etc/issue -F perm=wa -k system-locale
-a always,exit -F path=/etc/hosts -F perm=wa -k system-locale
-a always,exit -F path=/etc/hostname -F perm=wa -k system-locale
-a always,exit -F arch=b64 -S chmod,fchmod,fchmodat -F auid>=1000 -F auid!=4294967295 -F key=perm_mod
-a always,exit -F arch=b64 -S chown,fchown,lchown,fchownat -F auid>=1000 -F auid!=4294967295 -F key=perm_mod
-a always,exit -F arch=b64 -S setxattr,lsetxattr,fsetxattr,removexattr,lremovexattr,fremovexattr -F auid>=1000 -F auid!=4294967295 -F key=perm_mod
-a always,exit -F arch=b64 -S open,truncate,ftruncate,creat,openat,open_by_handle_at -F exit=-EACCES -F auid>=1000 -F auid!=4294967295 -F key=access
-a always,exit -F arch=b64 -S open,truncate,ftruncate,creat,openat,open_by_handle_at -F exit=-EPERM -F auid>=1000 -F auid!=4294967295 -F key=access
-a always,exit -F arch=b64 -S mount -F auid>=1000 -F auid!=4294967295 -F key=export
EOF
cat > /etc/audit/rules.d/31-privileged.rules <<EOF
-a always,exit -F path=/bin/passwd -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/bin/ping -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/bin/su -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/sbin/mount.nfs -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/atop -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/cgexec -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/chage -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/chfn -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/chsh -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/expiry -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/fusermount -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/gpasswd -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/ksu -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/mailq -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/mandb -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/man -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/newgidmap -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/newgrp -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/newuidmap -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/pkexec -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/staprun -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/bin/sudo -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/sbin/nullmailer-queue -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
-a always,exit -F path=/usr/sbin/rscsi -F perm=x -F auid>=1000 -F auid!=4294967295 -F key=privileged
EOF
systemctl enable auditd

cat > /etc/smartd.conf <<EOF
DEVICESCAN -a -o on -S on -s (S/../.././02|L/../../6/03) -H -m root
EOF
systemctl enable smartd

systemctl enable systemd-networkd

cat > /etc/systemd/timesyncd.conf <<EOF
[Time]
NTP=192.168.180.1
EOF
systemctl enable systemd-timesyncd

cat > /etc/systemd/resolved.conf <<EOF
[Resolve]
DNS=192.168.180.1
DNS=192.168.181.13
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

useradd -G wheel toor
semanage login -a -s staff_u toor
printf "toor:$(openssl rand -base64 16)" | chpasswd
mkdir -m 0750 /home/toor/.ssh && cat > /home/toor/.ssh/authorized_keys <<EOF                                                                                                                                                            
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL6fabrxoskifxFtfW/9U9pr2xHsTCcdb1nhzgYm1m6t dkleiner@briar
EOF
chown -R toor:toor /home/toor/.ssh

systemctl enable haveged

semanage login -a -s root root
sed -i -e 's/^root.*/root ALL=(ALL:ALL) ROLE=sysadm_r TYPE=sysadm_t NOPASSWD: ALL/g' /etc/sudoers

sepolgen-ifgen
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

sleep 1

umount -R /mnt
cryptsetup close keystore

# efibootmgr -v -c -b 0 -d /dev/sda -L Gentoo -l \\EFI\\Linux\\gentoo-6.18.35-gentoo-dist-bin.efi