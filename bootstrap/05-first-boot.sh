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

mkdir -p /usr/share/ssl/certs
ln -sfn /usr/share/ssl/certs /usr/local/share/ca-certificates
cp /root/.keystore/pki/DCG_ROOT_CA/DCG_Root_CA_2.crt /usr/share/ssl/certs
cp /root/.keystore/pki/DCG_ID_CA/DCG_ID_CA_10.crt /usr/share/ssl/certs
cp /root/.keystore/pki/DCG_SW_CA/DCG_SW_CA_11.crt /usr/share/ssl/certs
restorecon -Rv /usr/share/ssl/certs
update-ca-certificates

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

setsebool -P allow_mount_anyfile on

cat > /etc/security/access.conf <<EOF
+:root:LOCAL
+:postgres:LOCAL
+:root:2001:480::/32
+:root:134.207.0.0/16
+:root:192.168.180.0/23
+:@lddevel:ALL
-:ALL:ALL
EOF

cp /var/db/repos/dcg2/bootstrap/var/lib/iptables/rules-save /var/lib/iptables/
systemctl enable --now iptables-restore
cp /var/db/repos/dcg2/bootstrap/var/lib/ip6tables/rules-save /var/lib/ip6tables/
systemctl enable --now ip6tables-restore

cat > /etc/unixODBC/odbc.ini <<EOF
[system]
Description         = PostgreSQL connection to system database
Driver              = PostgreSQL
Database            = system
Servername          = 127.0.0.1
UserName            = system
Password            = system
Port                = 5432
Protocol            = 13.0
ReadOnly            = Yes
RowVersioning       = No
ShowSystemTables    = No
ConnSettings        =
EOF

cat > /etc/unixODBC/odbcinst.ini <<EOF
[PostgreSQL]
Description = ODBC for PostgreSQL
Driver = /usr/lib64/psqlodbcw.so
EOF

mkdir -p /var/lib/openldap-data/{pcache,kerberos}

PKI_HOME=/root/.keystore/pki

env SAN="DNS.1:ldap.largedata.net,DNS.2:localhost,IP:127.0.0.1" \
openssl ca -config ${PKI_HOME}/openssl.cnf -name DCG_SW_CA \
	-days 3650 -batch -out /etc/openldap/certs/server.crt -extensions dcg_sw_cert \
	-quiet -infiles <(
	openssl req -new -utf8 -config ${PKI_HOME}/openssl.cnf \
		-nodes -newkey rsa:4096 -sha384 -quiet \
		-keyout /etc/openldap/certs/server.key -subj "${DN}/CN=ldap" \
)


env SAN="DNS.1:ldap.largedata.net,DNS.2:localhost,IP:127.0.0.1" \
openssl ca -config ${PKI_HOME}/openssl.cnf -name DCG_SW_CA \
	-days 3650 -batch -out /etc/openldap/certs/server.crt -extensions dcg_sw_cert \
	-quiet -infiles <(
	openssl req -new -utf8 -config ${PKI_HOME}/openssl.cnf \
		-nodes -newkey rsa:4096 -sha384 -quiet \
		-keyout /etc/openldap/certs/server.key -subj "${DN}/CN=ldap" \
)

env SAN="email:ldap@largedata.net" \
openssl ca -config ${PKI_HOME}/openssl.cnf -name DCG_ID_CA \
	-days 3650 -batch -out /etc/openldap/certs/client.crt -extensions dcg_id_cert \
	-quiet -infiles <(
	openssl req -new -utf8 -config ${PKI_HOME}/openssl.cnf \
		-nodes -newkey rsa:4096 -sha384 -quiet \
		-keyout /etc/openldap/certs/client.key -subj "${DN}/CN=ldap-client" \
)


env SAN="DNS.1:system-db.largedata.net,DNS.2:localhost,IP:127.0.0.1" \
openssl ca -config ${PKI_HOME}/openssl.cnf -name DCG_SW_CA \
	-days 3650 -batch -out /etc/postgresql-18/server.crt -extensions dcg_sw_cert \
	-quiet -infiles <(
	openssl req -new -utf8 -config ${PKI_HOME}/openssl.cnf \
		-nodes -newkey rsa:4096 -sha384 -quiet \
		-keyout /etc/postgresql-18/server.key -subj "${DN}/CN=system-db" \
)
