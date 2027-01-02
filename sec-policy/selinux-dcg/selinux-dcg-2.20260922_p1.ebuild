EAPI="8"

IUSE=""
MODS="dcg"
BASEPOL="2.20260922_p1"
POLICY_FILES="dcg.if dcg.te dcg.fc"

inherit selinux-policy-2

DESCRIPTION="Distributed Computing Group custom SELinux policy"

if [[ ${PV} != 9999* ]] ; then
        KEYWORDS="amd64 arm arm64 x86"
fi

DEPEND+="
	sec-policy/selinux-afs[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-postfix[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-rpc[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-sssd[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-sudo[${SELINUX_POLICY_USEDEP}]
"
RDEPEND+="
	sec-policy/selinux-afs[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-postfix[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-rpc[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-sssd[${SELINUX_POLICY_USEDEP}]
	sec-policy/selinux-sudo[${SELINUX_POLICY_USEDEP}]
"
