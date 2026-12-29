#!/usr/bin/env bash
#
# The IKE fragment and rule file, run the way the deploy runs them, with
# /usr/local/etc and /usr/ports moved into the check folder and commands stubbed.
# The stub folder stands before the PATH of the caller: a command that no stub
# names runs as the host has it.

[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE
set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
[ -f "$featureRoot/host/install/feature-mvpn.1.ike.txt" ] || { echo 'FAIL no IKE fragment to check' ; exit 1 ; }
[ -f "$featureRoot/data/ipfw.d/ipfw-mvpn-ike.sh" ] || { echo 'FAIL no IKE firewall rule file to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnIkeCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
mkdir -p "$checkRoot/bin" "$checkRoot/etc/swanctl" "$checkRoot/etc/strongswan.d/charon"
for stubName in sysrc service make mvpn-cert swanctl ; do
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
		sed -e "s|/usr/local/etc/|$checkRoot/etc/|g" -e "s|/usr/ports/|$checkRoot/ports/|g" -e "s|/usr/local/sbin/|$checkRoot/bin/|g" "$featureRoot/host/install/feature-mvpn.1.ike.txt"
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

ikeWords="MVPN_NAME=vpn.example.test MVPN_IPV4=192.0.2.1 MVPN_IPV6=2001:db8::1 MVPN_RADIUS_ADDRESS=127.0.0.1 MVPN_POOL_IPV4_IKE=10.0.0.0/16 MVPN_POOL_IPV6_IKE=fd00::/80 MVPN_CERT_NAME=vpn"
certCall="mvpn-cert $checkRoot/etc/nginx/cert/vpn.key $checkRoot/etc/nginx/cert/vpn.crt"

check "the IKE switch no ends well, installs and writes nothing" 'runIke MVPN_IKEV2=no && [ ! -s "$checkRoot/calls.log" ] && [ ! -e "$checkRoot/etc/swanctl/swanctl.conf" ] && [ ! -e "$checkRoot/etc/mvpn" ]'
check "a leftover MVPN_IKEV1=yes turns nothing on" 'runIke MVPN_IKEV2=no MVPN_IKEV1=yes $ikeWords MVPN_RADIUS_SECRET=one && [ ! -s "$checkRoot/calls.log" ] && [ ! -e "$checkRoot/etc/swanctl/swanctl.conf" ] && [ ! -e "$checkRoot/etc/mvpn" ]'
check "with no settings file the IKE rule file adds no rule" 'runRules && [ ! -s "$checkRoot/rules.out" ]'

check "IKE with no ports tree stops and says so" '! runIke MVPN_IKEV2=yes $ikeWords "MVPN_RADIUS_SECRET=one" && grep -q "ERROR: MVPN_IKEV2 is yes and the host has no ports tree" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
mkdir -p "$checkRoot/ports/security/strongswan"

check "IKEv2 yes installs, a leftover MVPN_IKEV1=yes beside it" 'runIke MVPN_IKEV2=yes MVPN_IKEV1=yes $ikeWords "MVPN_RADIUS_SECRET=a|b&c\\d"'
check "swanctl.conf is the head, the IKEv2 part and the tail, filled" 'sed -e "s|@MVPN_NAME@|vpn.example.test|g" -e "s|@MVPN_IPV4@|192.0.2.1|g" -e "s|@MVPN_IPV6@|2001:db8::1|g" "$featureRoot/data/mvpn-swanctl/swanctl.head.conf" "$featureRoot/data/mvpn-swanctl/swanctl.ikev2.conf" "$featureRoot/data/mvpn-swanctl/swanctl.tail.conf" | cmp -s - "$checkRoot/etc/swanctl/swanctl.conf"'
check "it holds the four connections" '[ "$( connectionNames )" = "ike2-swan4 ike2-swan6 ike2-ip4 ike2-ip6 " ]'
check "every connection is version 2" '[ "$( sed -n "s/^        version = //p" "$checkRoot/etc/swanctl/swanctl.conf" | tr "\n" " " )" = "2 2 2 2 " ]'
check "it holds the host name and addresses and no placeholder" 'grep -q -x "            id = @ip4.vpn.example.test" "$checkRoot/etc/swanctl/swanctl.conf" && grep -q -x "        local_addrs = 192.0.2.1" "$checkRoot/etc/swanctl/swanctl.conf" && grep -q -x "        local_addrs = 2001:db8::1" "$checkRoot/etc/swanctl/swanctl.conf" && ! grep -q "@MVPN_" "$checkRoot/etc/swanctl/swanctl.conf"'
check "the RADIUS client settings hold the address and the secret as given" 'grep -q -x "                address = 127.0.0.1" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" && grep -q -x -F "                secret = a|b&c\\d" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" && ! grep -q "@MVPN_" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf"'
check "and are closed to others" '[ "$( ls -l "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" | cut -c1-10 )" = "-rw-------" ]'
check "no scratch file is left" '[ "$( ls -A "$checkRoot/etc/swanctl" )" = swanctl.conf ] && [ "$( ls -A "$checkRoot/etc/strongswan.d/charon" )" = eap-radius.conf ]'
check "a strongSwan that is built is not built again, and the service is enabled" '! grep -q "^make" "$checkRoot/calls.log" && grep -q -x "service strongswan enable" "$checkRoot/calls.log"'
# the standard router script drops 10.0.0.0/8 arriving on wan at rule 231: decrypted traffic of the pool alone jumps it
check "the IKE rule file opens IKE, ESP and the IPv6 pool, and takes the decrypted traffic of its pool past the wan drop" 'runRules && [ "$( cat "$checkRoot/rules.out" )" = "ipfw add 310 allow ip6 from any to fd00::/80
ipfw add 230 skipto 232 ip from 10.0.0.0/16 to any in recv wan ipsec
ipfw add 504 allow udp from any to me 500,4500 keep-state // swan-ipsec-total-traffic
ipfw add 505 allow esp from any to me keep-state" ]'

check "IKEv2 alone gives the four IKEv2 connections" 'runIke MVPN_IKEV2=yes $ikeWords MVPN_RADIUS_SECRET=one && [ "$( connectionNames )" = "ike2-swan4 ike2-swan6 ike2-ip4 ike2-ip6 " ]'
check "and closes the connections block" '[ "$( tail -1 "$checkRoot/etc/swanctl/swanctl.conf" )" = "}" ]'
# a stale line in each file stays in the bytes of a second run that does not write the file whole
bytesFirst="$( cksum "$checkRoot/etc/swanctl/swanctl.conf" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" "$checkRoot/etc/mvpn/ike.conf" )"
for staleFile in swanctl/swanctl.conf strongswan.d/charon/eap-radius.conf mvpn/ike.conf ; do echo stale >> "$checkRoot/etc/$staleFile" ; done
check "a second deploy writes swanctl.conf, eap-radius.conf and ike.conf whole, the same bytes" 'runIke MVPN_IKEV2=yes $ikeWords MVPN_RADIUS_SECRET=one && [ "$( cksum "$checkRoot/etc/swanctl/swanctl.conf" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" "$checkRoot/etc/mvpn/ike.conf" )" = "$bytesFirst" ]'

# a second name of a file keeps the old bytes only where the new file is renamed over the first
for writtenName in swanctl/swanctl.conf strongswan.d/charon/eap-radius.conf mvpn/ike.conf ; do
	echo stale >> "$checkRoot/etc/$writtenName"
	rm -f "$checkRoot/${writtenName##*/}.held"
	ln "$checkRoot/etc/$writtenName" "$checkRoot/${writtenName##*/}.held"
done
chmod 640 "$checkRoot/etc/swanctl/swanctl.conf" "$checkRoot/etc/mvpn/ike.conf"
chmod 644 "$checkRoot/etc/strongswan.d/charon/eap-radius.conf"
check "swanctl.conf, eap-radius.conf and ike.conf are written beside and renamed over" 'runIke MVPN_IKEV2=yes $ikeWords MVPN_RADIUS_SECRET=two && grep -q -x stale "$checkRoot/swanctl.conf.held" && grep -q -x stale "$checkRoot/eap-radius.conf.held" && grep -q -x stale "$checkRoot/ike.conf.held" && ! grep -q -x stale "$checkRoot/etc/swanctl/swanctl.conf" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" "$checkRoot/etc/mvpn/ike.conf"'
check "the two open files keep their mode, the secret file is closed, and no scratch file is left" '[ "$( ls -l "$checkRoot/etc/swanctl/swanctl.conf" | cut -c1-10 ) $( ls -l "$checkRoot/etc/mvpn/ike.conf" | cut -c1-10 ) $( ls -l "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" | cut -c1-10 )" = "-rw-r----- -rw-r----- -rw-------" ] && [ "$( ls -A "$checkRoot/etc/swanctl" ) $( ls -A "$checkRoot/etc/strongswan.d/charon" ) $( ls -A "$checkRoot/etc/mvpn" )" = "swanctl.conf eap-radius.conf ike.conf" ]'
rm -f "$checkRoot/etc/swanctl/swanctl.conf" "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" "$checkRoot/etc/mvpn/ike.conf"
check "new files take the mode the umask of the deploy gives, and the secret file is closed" '( umask 027 && runIke MVPN_IKEV2=yes $ikeWords MVPN_RADIUS_SECRET=one ) && [ "$( ls -l "$checkRoot/etc/swanctl/swanctl.conf" | cut -c1-10 ) $( ls -l "$checkRoot/etc/mvpn/ike.conf" | cut -c1-10 ) $( ls -l "$checkRoot/etc/strongswan.d/charon/eap-radius.conf" | cut -c1-10 )" = "-rw-r----- -rw-r----- -rw-------" ]'

check "a strongSwan that is not built is built from ports with EAPRADIUS and locked" 'runIke MVPN_IKEV2=yes $ikeWords MVPN_RADIUS_SECRET=one STUB_PKG_QUERY=0 && grep -q -x "make reinstall" "$checkRoot/calls.log" && grep -q -x "pkg lock -y strongswan" "$checkRoot/calls.log"'

for inputName in $( printf '%s\n' $ikeWords | sed 's/=.*$//' ) MVPN_RADIUS_SECRET ; do
	check "IKE without $inputName stops and names it" '! runIke MVPN_IKEV2=yes $( printf "%s\n" $ikeWords MVPN_RADIUS_SECRET=one | grep -v "^$inputName=" ) && grep -q "ERROR: MVPN_IKEV2 is yes and $inputName is not set" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
done

check "a node runs mvpn-cert with the key and chain of the named certificate" 'runIke MVPN_IKEV2=yes $ikeWords MVPN_RADIUS_SECRET=one && grep -q -x "$certCall" "$checkRoot/calls.log"'
check "and every day again, so a renewed certificate is taken" ': > "$checkRoot/calls.log" && "$checkRoot/etc/periodic/daily/mvpn-cert" && [ "$( cat "$checkRoot/calls.log" )" = "$certCall" ]'
check "a node then starts strongSwan and loads its connections" 'runIke MVPN_IKEV2=yes $ikeWords MVPN_RADIUS_SECRET=one && [ "$( tail -3 "$checkRoot/calls.log" )" = "$certCall
service strongswan restart
swanctl --load-all" ]'
for badPool in fd00::/96 fd00::/128 fd00:: ; do
	check "an IKE pool narrower than /95 is refused before anything is installed: $badPool" '! runIke MVPN_IKEV2=yes $ikeWords MVPN_RADIUS_SECRET=one MVPN_POOL_IPV6_IKE=$badPool && grep -q -x "ERROR: MVPN_POOL_IPV6_IKE is not an IPv6 pool of /95 or wider" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
done
check "an IKE pool of /95 is taken" 'runIke MVPN_IKEV2=yes $ikeWords MVPN_RADIUS_SECRET=one MVPN_POOL_IPV6_IKE=fd00::/95'

# the machine package has its own certificate owner, known by the files it brings
mkdir -p "$checkRoot/files/mvpn-machine"
cp -R "$featureRoot/data/mvpn-swanctl" "$checkRoot/files/"
rm -rf "$checkRoot/etc/periodic"
check "a machine needs no certificate name, and the feature runs no mvpn-cert there" 'runIke MVPN_IKEV2=yes $ikeWords MVPN_CERT_NAME= MVPN_RADIUS_SECRET=one MDCI_FILES_PATH="$checkRoot/files" && ! grep -q "^mvpn-cert" "$checkRoot/calls.log" && [ ! -e "$checkRoot/etc/periodic" ]'

check "nor does the feature start strongSwan there, which the machine does after its certificate" 'runIke MVPN_IKEV2=yes $ikeWords MVPN_CERT_NAME= MVPN_RADIUS_SECRET=one MDCI_FILES_PATH="$checkRoot/files" && ! grep -q -e "strongswan restart" -e "^swanctl" "$checkRoot/calls.log"'
check "no file of the feature that a build or a host reads names IKEv1 or XAuth" '! grep -r -q -i -E "ikev1|ike1|xauth" "$featureRoot/builders" "$featureRoot/data" "$featureRoot/host" "$featureRoot/sh-lib" "$featureRoot/project.inf"'
check "the feature runs the IKE fragment" 'grep -q -F "image-install:exec-update-before:host/install/feature-mvpn.1.ike.txt" "$featureRoot/project.inf"'
check "the feature stages and places its templates" 'grep -q -F "image-prepare:sync-source-files:.:data/mvpn-swanctl:mvpn-swanctl" "$featureRoot/project.inf" && grep -q -F "image-install:deploy-sync-files:mvpn-swanctl:/usr/local/mdci-files/mvpn-swanctl" "$featureRoot/project.inf"'

echo "$failCount failed"
[ "$failCount" = 0 ]
