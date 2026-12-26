#!/usr/bin/env bash
#
# The IKE fragment works where MVPN_IKEV2 or MVPN_IKEV1 is yes. It puts
# swanctl.conf together from the template of each protocol that is on, fills the
# RADIUS client settings, and stops loudly on a missing input or ports tree.
# It runs the way the deploy runs it, with /usr/local/etc and /usr/ports moved
# into the check folder and the host commands replaced by stubs that log.
# The stub folder stands before the PATH of the caller: a command of the
# fragment that no stub names runs as the host has it.

set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
[ -f "$featureRoot/host/install/feature-mvpn.1.ike.txt" ] || { echo 'FAIL no IKE fragment to check' ; exit 1 ; }
[ -f "$featureRoot/data/ipfw.d/ipfw-mvpn-ike.sh" ] || { echo 'FAIL no IKE firewall rule file to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnIkeCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
mkdir -p "$checkRoot/bin" "$checkRoot/etc/swanctl" "$checkRoot/etc/strongswan.d/charon"
for stubName in sysrc service make ; do
	printf '%s\n' '#!/bin/sh' "echo \"$stubName \$*\" >> \"$checkRoot/calls.log\"" > "$checkRoot/bin/$stubName"
done
printf '%s\n' '#!/bin/sh' "echo \"pkg \$*\" >> \"$checkRoot/calls.log\"" '[ "$1" != query ] || echo "${STUB_PKG_QUERY:-1}"' > "$checkRoot/bin/pkg"
chmod +x "$checkRoot/bin"/*
failCount=0

check() {
	if eval "$2" ; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failCount=$(( failCount + 1 ))
	fi
}

runIke() {
	: > "$checkRoot/calls.log"
	{
		echo "( set -e ; eval \"\$( cat << 'BLK_CHECK'"
		sed -e "s|/usr/local/etc/|$checkRoot/etc/|g" -e "s|/usr/ports/|$checkRoot/ports/|g" "$featureRoot/host/install/feature-mvpn.1.ike.txt"
		echo
		echo 'BLK_CHECK'
		echo ')" )'
	} | env -i PATH="$checkRoot/bin:$PATH" MDCI_FILES_PATH="$featureRoot/data" "$@" bash > "$checkRoot/run.out" 2>&1
}

runRules() {
	sed "s|/usr/local/etc/|$checkRoot/etc/|g" "$featureRoot/data/ipfw.d/ipfw-mvpn-ike.sh" > "$checkRoot/rules.sh"
	( fwcmd="echo ipfw" ; . "$checkRoot/rules.sh" ) > "$checkRoot/rules.out" 2>&1
}

connectionNames() {
	sed -n 's/^    \(ike[12]-[a-z0-9]*\) {$/\1/p' "$checkRoot/etc/swanctl/swanctl.conf" | tr '\n' ' '
}

ikeWords="MVPN_NAME=vpn.example.test MVPN_IPV4=192.0.2.1 MVPN_IPV6=2001:db8::1 MVPN_RADIUS_ADDRESS=127.0.0.1 MVPN_POOL_IPV4_IKE=10.0.0.0/16 MVPN_POOL_IPV6_IKE=fd00::/80"

check "both IKE switches no ends well, installs and writes nothing" 'runIke MVPN_IKEV2=no MVPN_IKEV1=no && [ ! -s "$checkRoot/calls.log" ] && [ ! -e "$checkRoot/etc/swanctl/swanctl.conf" ] && [ ! -e "$checkRoot/etc/mvpn" ]'
check "with no settings file the IKE rule file adds no rule" 'runRules && [ ! -s "$checkRoot/rules.out" ]'

check "IKE with no ports tree stops and says so" '! runIke MVPN_IKEV2=yes MVPN_IKEV1=yes $ikeWords "MVPN_RADIUS_SECRET=one" && grep -q "ERROR: MVPN_IKEV2 or MVPN_IKEV1 is yes and the host has no ports tree" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
mkdir -p "$checkRoot/ports/security/strongswan"

check "IKEv2 and IKEv1 both yes install" 'runIke MVPN_IKEV2=yes MVPN_IKEV1=yes $ikeWords "MVPN_RADIUS_SECRET=a|b&c\\d"'
check "swanctl.conf is the head, the IKEv2 part, the IKEv1 part and the tail, filled" 'sed -e "s|@MVPN_NAME@|vpn.example.test|g" -e "s|@MVPN_IPV4@|192.0.2.1|g" -e "s|@MVPN_IPV6@|2001:db8::1|g" "$featureRoot/data/mvpn-swanctl/swanctl.head.conf" "$featureRoot/data/mvpn-swanctl/swanctl.ikev2.conf" "$featureRoot/data/mvpn-swanctl/swanctl.ikev1.conf" "$featureRoot/data/mvpn-swanctl/swanctl.tail.conf" | cmp -s - "$checkRoot/etc/swanctl/swanctl.conf"'
check "it holds the five connections" '[ "$( connectionNames )" = "ike2-swan4 ike2-swan6 ike2-ip4 ike2-ip6 ike1-swan " ]'
check "it holds the host name and addresses and no placeholder" 'grep -q -x "            id = @ip4.vpn.example.test" "$checkRoot/etc/swanctl/swanctl.conf" && grep -q -x "        local_addrs = 192.0.2.1, 2001:db8::1" "$checkRoot/etc/swanctl/swanctl.conf" && ! grep -q "@MVPN_" "$checkRoot/etc/swanctl/swanctl.conf"'
check "the RADIUS client settings hold the address and the secret as given" 'grep -q -x "                address = 127.0.0.1" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" && grep -q -x -F "                secret = a|b&c\\d" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" && ! grep -q "@MVPN_" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf"'
check "and are closed to others" '[ "$( ls -l "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" | cut -c1-10 )" = "-rw-------" ]'
check "no scratch file is left" '[ "$( ls -A "$checkRoot/etc/swanctl" )" = swanctl.conf ] && [ "$( ls -A "$checkRoot/etc/strongswan.d/charon" )" = eap-radius.conf ]'
check "a strongSwan that is built is not built again, and the service is enabled" '! grep -q "^make" "$checkRoot/calls.log" && grep -q -x "service strongswan enable" "$checkRoot/calls.log"'
check "the IKE rule file opens IKE, ESP and the IPv6 pool" 'runRules && [ "$( cat "$checkRoot/rules.out" )" = "ipfw add 310 allow ip6 from any to fd00::/80
ipfw add 504 allow udp from any to me 500,4500 keep-state // swan-ipsec-total-traffic
ipfw add 505 allow esp from any to me keep-state" ]'

check "IKEv2 alone gives the four IKEv2 connections" 'runIke MVPN_IKEV2=yes MVPN_IKEV1=no $ikeWords MVPN_RADIUS_SECRET=one && [ "$( connectionNames )" = "ike2-swan4 ike2-swan6 ike2-ip4 ike2-ip6 " ]'
check "IKEv1 alone gives the one IKEv1 connection" 'runIke MVPN_IKEV2=no MVPN_IKEV1=yes $ikeWords MVPN_RADIUS_SECRET=one && [ "$( connectionNames )" = "ike1-swan " ]'
check "each of them still closes the connections block" '[ "$( tail -1 "$checkRoot/etc/swanctl/swanctl.conf" )" = "}" ]'

check "a strongSwan that is not built is built from ports with EAPRADIUS and locked" 'runIke MVPN_IKEV2=yes MVPN_IKEV1=no $ikeWords MVPN_RADIUS_SECRET=one STUB_PKG_QUERY=0 && grep -q -x "make reinstall" "$checkRoot/calls.log" && grep -q -x "pkg lock -y strongswan" "$checkRoot/calls.log"'

for inputName in $( printf '%s\n' $ikeWords | sed 's/=.*$//' ) MVPN_RADIUS_SECRET ; do
	check "IKE without $inputName stops and names it" '! runIke MVPN_IKEV2=yes MVPN_IKEV1=yes $( printf "%s\n" $ikeWords MVPN_RADIUS_SECRET=one | grep -v "^$inputName=" ) && grep -q "ERROR: MVPN_IKEV2 or MVPN_IKEV1 is yes and $inputName is not set" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
done

check "the feature runs the IKE fragment" 'grep -q -F "image-install:exec-update-before:host/install/feature-mvpn.1.ike.txt" "$featureRoot/project.inf"'
check "the feature stages and places its templates" 'grep -q -F "image-prepare:sync-source-files:.:data/mvpn-swanctl:mvpn-swanctl" "$featureRoot/project.inf" && grep -q -F "image-install:deploy-sync-files:mvpn-swanctl:/usr/local/mdci-files/mvpn-swanctl" "$featureRoot/project.inf"'

echo "$failCount failed"
[ "$failCount" = 0 ]
