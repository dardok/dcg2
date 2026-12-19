EAPI="8"

IUSE=""
MODS="dcg-core"
BASEPOL="2.20260922_p1"
POLICY_FILES="dcg-core.te dcg-core.fc"

inherit selinux-policy-2

DESCRIPTION="Distributed Computing Group custom SELinux policy (core systems)"

if [[ ${PV} != 9999* ]] ; then
        KEYWORDS="amd64 arm arm64 x86"
fi

DEPEND+="
	sec-policy/selinux-apache[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-dhcp[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-kerberos[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-ldap[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-postfix[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-rpc[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-sssd[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-sudo[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-tftp[${SELINUX_POLICY_USEDEP}]
"
RDEPEND+="
	sec-policy/selinux-apache[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-dhcp[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-kerberos[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-ldap[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-postfix[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-rpc[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-sssd[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-sudo[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-tftp[${SELINUX_POLICY_USEDEP}]
"
